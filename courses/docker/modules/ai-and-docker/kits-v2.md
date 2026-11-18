---
id: kits-v2
title: Kits v2
summary: "Read and write the kits that sbx's built-in agents still use. Take a v2 spec.yaml apart block by block: kinds, the sandbox block, arguments and how they are passed, instructions, credentials, network rules, ports, setup and its order, static files and volumes. Validate, inspect and pack kits, push one to a registry over TLS and read the OCI artifact it becomes, pull it back, and follow its provenance. Sign a kit with a key, verify it, break the signature, and turn on the signature policy. Then map v1 fields to v2, and v2 surfaces to v3."
minutes: 45
sandbox: none
objectives:
  - Choose between v1, v2 and v3 kits, and pass a v2 kit, a mixin or an image override to sbx
  - Write a v2 spec.yaml for a mixin and a sandbox kit, with arguments, credentials, network rules, ports, setup, static files and volumes, and predict the order they are applied in
  - Validate, inspect, pack, push and pull a v2 kit, and read the OCI artifact, its referrers and its provenance
  - Sign a kit directory and an OCI kit with a key, verify them, and predict what breaks a signature and what the signature policy refuses
  - Migrate a v1 kit to v2, and map each v2 surface to its v3 equivalent
sources:
  - title: Kits v2
    url: https://docs.docker.com/ai/sandboxes/customize/kits-v2/
  - title: Use kits
    url: https://docs.docker.com/ai/sandboxes/customize/use-kits/
  - title: Credentials
    url: https://docs.docker.com/ai/sandboxes/configuration/credentials/
  - title: Settings
    url: https://docs.docker.com/ai/sandboxes/configuration/settings/
resources:
  - title: "The v2 kit specification"
    url: https://github.com/docker/sbx-kits-contrib/blob/main/spec/SPEC-v2.md
    kind: spec
    note: "The normative grammar for schemaVersion \"2\": every block, field and rule this lesson uses."
  - title: "sbx kit reference"
    url: https://docs.docker.com/reference/cli/sbx/kit/
    kind: reference
    note: "Every kit subcommand and flag, generated from the CLI."
  - title: "Sigstore bundle format"
    url: https://docs.sigstore.dev/about/bundle/
    kind: docs
    note: "What a kit.sig.bundle holds: the verification material and the message signature."
  - title: "OCI referrers tag schema"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#referrers-tag-schema
    kind: spec
    note: "The sha256-<digest> tag a client writes when a registry has no referrers API, as registry:3 in this lesson."
---

## Where v2 fits

The last lesson built v3 kits: OCI images made by a BuildKit frontend. v3 is where new kits go, but it isn't the only format `sbx` reads:

- "V2 kits remain supported." (from the docs) A v2 kit is a directory with a `spec.yaml` and an optional `files/` tree. No image is built: `sbx` applies it to a sandbox when the sandbox is created.
- "Built-in shortcuts such as `claude` and `codex` select v2 kits and still work with v2 mixins." (from the docs) So every `sbx run claude --kit ./team-config` you have seen in this module used v2.
- "V3 workloads and mixins can't be combined with v1 or v2 kits. V1 also remains supported." (from the docs)

| | v1 | v2 | v3 |
|---|---|---|---|
| Source | `spec.yaml`, `schemaVersion: "1"` | `spec.yaml`, `schemaVersion: "2"`, plus `files/` | A descriptor with `# syntax=docker/sandbox-kit:3` and a Dockerfile recipe |
| Built by | Nothing: applied at creation | Nothing: applied at creation | `docker buildx build` |
| Published with | `sbx kit push` (a ZIP layer) | `sbx kit push` (a tar+gzip layer, the spec in the config) | Buildx, as an ordinary image |
| Works with | `claude`, `codex` and other built-ins, v1 and v2 mixins | The same | v3 only |

"Schema v2 is supported starting with Docker Sandboxes version 0.36." (from the docs)

Every capture in this lesson comes from `sbx` v0.46.0 in the lab container on a Linux arm64 node, as in the earlier sandbox lessons. It has no KVM and no Docker sign-in, so no sandbox runs there. Everything that only reads, checks, packages, signs or publishes a kit works, and that is most of this lesson. A command that needs a sandbox prints a `401` instead:

```console
$ sbx kit add nothere ./lint-tools
WARN: sentinel connection unavailable, sandbox lifecycle may not be tracked: sentinel session rejected: HTTP/1.1 401 Unauthorized
error: failed to look up sandbox: lookup runtime: request failed: 401 Unauthorized: user is not authenticated to Docker: no default account profile set: secret not found no valid user session found, please sign in to Docker to proceed
  try: sbx login
```

`sbx kit add` had to find the sandbox `nothere` first. Looking up sandboxes needs a Docker session, and there wasn't one.

### The kit commands

```console
$ sbx kit --help
EXPERIMENTAL: this command may change or be removed in future releases.

Manage kit artifacts.

Kits are declarative YAML artifacts that define sandbox agents or extend them
with additional credentials, network policies, environment variables, startup
commands, and files.

Usage:
  sbx kit COMMAND

Available Commands:
  add         Add a mixin to a sandbox
  builder     Manage the kit builder sandbox
  inspect     Display details about a kit artifact
  pack        Package a directory as a kit artifact
  provenance  Show the SLSA provenance attached to a kit
  pull        Pull a kit artifact from an OCI registry
  push        Push a kit artifact to an OCI registry
  sign        Sign a kit artifact
  validate    Validate a kit artifact
  verify      Verify a kit artifact's signature

Flags:
  -h, --help   help for kit

Global Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging

Use "sbx kit COMMAND --help" for more information about a command.
```

The whole group is marked `EXPERIMENTAL`, and each subcommand's help in this lesson repeats that line. The help calls kits "declarative YAML artifacts", which is the v2 view: a v3 kit is an image, and "Use Buildx for v3 kits. The `sbx kit pack`, `push`, and `pull` commands are for v1 and v2 kits." (from the docs) `validate`, `inspect`, `sign`, `verify` and `provenance` read either. `builder` manages "the kit builder sandbox" (from the help); this lesson doesn't use it.

## Use existing kits

A **sandbox kit** defines the agent environment, and a **mixin** adds tools or configuration to one. "Pass a sandbox kit in place of the agent name and add mixins with `--kit`" (from the docs):

```console
$ sbx run ./my-agent --name my-project --kit ./team-config
$ sbx run claude --name claude-project --kit ./team-config
```

The first line starts the sandbox kit in `./my-agent` with the mixin `./team-config`. The second adds the same mixin to the built-in `claude`, which is itself a v2 sandbox kit. "`sbx run` uses your current directory as the workspace. Append a project path to use another directory. To create without launching the agent, use `sbx create`; include a workspace path or `.` to mount a directory." (from the docs)

A reference can be a local directory, a ZIP file, an OCI artifact or a Git URL (from the docs):

- **Start relative paths with `./` or `../`** (from the docs). In the lab, `sbx kit inspect lint-tools` still found the directory, but a bare word can also be a built-in agent's name, such as `claude`, or a registry reference. The prefix leaves no doubt.
- **Docker Hub kits can drop `docker.io/`**: `<NAMESPACE>/<KIT>:<TAG>`.
- **Git URLs** take `ref` for the revision and `dir` for the kit's directory. Quote them, because `&` means "run in the background" to the shell:

```console
$ sbx run "git+https://github.com/<ORG>/<REPOSITORY>.git#ref=<COMMIT>&dir=my-agent"
```

"`git+ssh://` URLs work with your local SSH agent and Git credentials." (from the docs) Private registries use the registry secrets from the configuration lesson.

"Kit selection with `--kit` applies at creation. Recreate the sandbox to change its kit set, except for the limited updates supported by `sbx kit add`. That command restarts the sandbox while preserving packages, images, volumes, and agent history. Kits can't be removed from a running sandbox." (from the docs) The source policies from the last lesson apply to v2 as well, and "`kit.allowLocalKits` also governs v2 ZIP files." (from the docs)

### Replace a built-in agent's image

`--template` swaps the image a built-in agent runs in and keeps everything else: its configuration and its launch command. "The replacement image must support the same agent. For example, an image used with `claude` must have Claude Code installed." (from the docs)

Docker publishes the images as `docker/sandbox-templates:<variant>`. "Variants with a `-docker` suffix, such as `claude-code-docker`, include Docker Engine for building and running containers inside the sandbox. Built-in agents use these variants by default when you don't specify a custom template." (from the docs) If the agent doesn't need Docker, a variant without the suffix "uses fewer resources and doesn't require privileged mode" (from the docs):

```console
$ sbx run claude --template docker.io/docker/sandbox-templates:claude-code
```

Write the registry: "Unlike kit references, template references don't automatically expand to include `docker.io`." (from the docs)

To add tools, extend Docker's image. "Building a custom template requires Docker Desktop." (from the docs) This one adds the protocol buffer compiler and Rust to the Claude Code image:

```dockerfile
FROM docker/sandbox-templates:claude-code
USER root
RUN apt-get update && apt-get install -y protobuf-compiler
USER agent
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
```

- **`USER root`** because `apt-get` writes system directories. The base image ends as `agent`.
- **`USER agent`** before `rustup`: it installs into the running user's home, and the agent needs to find it under `/home/agent/`.
- **`curl --proto '=https' --tlsv1.2`** refuses anything but HTTPS with TLS 1.2 or later; `-sSf` is silent, still shows errors, and fails on an HTTP error. `sh -s -- -y` passes `-y` to the installer script so it doesn't ask questions.

"Install system packages as `root`, then switch back to `agent` before installing tools in the agent's home directory." (from the docs) Then build, push and use it:

```console
$ docker build -t docker.io/<NAMESPACE>/my-template:v1 --push .
$ sbx run claude --template docker.io/<NAMESPACE>/my-template:v1
```

"Because this image extends `claude-code`, use it with `claude`. For an image based on `codex`, use `codex`. For one based on `shell`, use `shell` to open Bash without an agent." (from the docs) New tools that download things need their hosts allowed, unless the sandbox uses `allow-all`:

```console
$ sbx policy allow network "*.example.com:443,example.com:443"
```

A template changes only the image. For "an environment with its own launch command and sandbox settings" (from the docs), write a sandbox kit, below, or a v3 workload.

```quiz
id: v2-template
question: "You built `my-template:v1` FROM `docker/sandbox-templates:codex` and ran `sbx run claude --template my-template:v1`. Name two things wrong."
options:
  - text: "The image is based on codex, so it must be used with `codex`; and the reference needs its registry, `docker.io/<NAMESPACE>/my-template:v1`"
    correct: true
  - text: "Nothing: `--template` installs the agent into any image"
    why: "The template keeps the agent's launch command. It doesn't install the agent, so `claude` needs an image with Claude Code in it."
  - text: "Only the tag: templates must be tagged `latest`"
    why: "Any tag works. The problems are the agent and the missing registry."
  - text: "`--template` works only with `sbx create`, not `sbx run`"
    why: "The docs run `sbx run claude --template …` directly."
explain: "A template must support the agent it is used with, and template references don't get `docker.io/` added the way kit references do."
```

## A v2 kit, block by block

This mixin is the running example. It adds a linter with the team's rules:

```console
$ find . -type f | sort
./claude-safe/spec.yaml
./lint-tools/files/home/.config/lint/rules.json
./lint-tools/files/workspace/.lintignore
./lint-tools/spec.yaml
./mybox/spec.yaml
```

`lint-tools/` is one kit: its `spec.yaml` and two static files. `claude-safe/` and `mybox/` are two sandbox kits used further down. The spec:

```yaml
schemaVersion: "2"
kind: mixin
name: lint-tools
displayName: Lint tools
version: "1.0.0"
description: A linter with the team's rules
args:
  mode:
    default: check
    enum: [check, fix]
  rules:
    default: "3"
    pattern: '^[0-9]+$'
    description: Rule set version
environment:
  variables:
    LINT_MODE: "${{ kit.args.mode }}"
permissions:
  network:
    allow: [rules.example.com, "*.lint.example.com:443"]
    deny: [telemetry.lint.example.com]
credentials:
  - service: lintapi
    description: Lint rules API
    apiKey:
      name: LINT_TOKEN
      proxyManaged: true
      inject:
        - domain: rules.example.com
          scheme: bearer
setup:
  install:
    - command: "apt-get install -y --no-install-recommends shellcheck"
      description: Install shellcheck
  startup:
    - command: [sh, -c, "echo started >> /tmp/lint.log"]
      background: true
  files:
    - path: /home/agent/.config/lint/rules-version
      content: "${{ kit.args.rules }}"
      onlyIfMissing: true
agentInstructions:
  content: Run `shellcheck` on every shell script you change.
```

`sbx kit validate` checks it, and `sbx kit inspect` summarizes it:

```console
$ sbx kit validate ./lint-tools
VALID: ./lint-tools (directory)
$ sbx kit validate ./lint-tools --json
{
  "reference": "./lint-tools",
  "kind": "directory",
  "valid": true,
  "warnings": []
}
$ sbx kit inspect ./lint-tools

  Name:           lint-tools
  Kind:           mixin
  Schema:         v2
  Display:        Lint tools
  Description:    A linter with the team's rules

  Arguments:
    mode:         default "check", one of "check", "fix"
    rules:        Rule set version (default "3", matching ^[0-9]+$)

  Policies:
    Network:      2 allow, 1 deny
    Credentials:  1 sources
    Environment:  1 variables, 1 proxy-managed
    Commands:     1 install, 1 startup, 1 init files
    Files:        1 home, 1 workspace
```

- **`VALID: ./lint-tools (directory)`**: the reference and the kind of source `sbx` found: `directory`, `zip` or `oci`.
- **`--json`** prints the same result as an object: `valid`, and `warnings`, an array of strings. It's empty here.
- **`Arguments`** prints each declaration: `rules` shows its `description` first.
- **`Policies`** counts each block. `1 proxy-managed` is the credential's `LINT_TOKEN`. `1 init files` is `setup.files`: the counter still uses the v1 name, `commands.initFiles`.

The rest of this section reads the spec one block at a time.

### The top-level fields

| Field | Required | Description (from the docs) |
|---|---|---|
| `schemaVersion` | Yes | "Spec schema version. Use `"2"` for this grammar." |
| `kind` | Yes | "`mixin` for kits that extend an agent; `sandbox` for kits that define one." |
| `name` | Yes | "Unique identifier. Lowercase alphanumeric with hyphens, 1 to 64 characters." |
| `version` | No | "Kit version." |
| `displayName` | No | "Human-readable name." |
| `description` | No | "Short description." |
| `sourceURL` | No | "Source repository or documentation URL." |
| `licenses` | No | "SPDX license identifiers." |
| `locked` | No | "Dotted paths child kits may not override." |
| `security` | No | "Container security settings. `security.privileged: true` runs the container in privileged mode." |
| `args` | No | "Arguments supplied when the kit is loaded. Schema v2 only." |

The name rule is checked:

```console
$ sbx kit validate ./bad2
error: manifest: invalid name "Bad_Two" (must be lowercase alphanumeric with hyphens, 1-64 chars); artifact validation failed
```

Unlike v3, `name` is required, and it is what `--kit-arg` prefixes and the `kits-memory` file names use.

### Two kinds

**`kind: mixin`** "layers capabilities onto an existing sandbox. It must not declare a `sandbox:` block, `extends:`, or `mixins:`." (from the docs)

```console
$ sbx kit validate ./bad3
error: artifact: 'sandbox:' block is only valid for kind "sandbox", not "mixin"; artifact validation failed
```

A mixin can name the one agent it is built for with `requires.agent`, which "is validated as a kit name and enforced during composition" (from the docs). This mixin also sets an instruction filename and a port:

```yaml
schemaVersion: "2"
kind: mixin
name: github-tools
requires:
  agent: claude
agentInstructions:
  filename: CLAUDE.md
  content: Use gh for GitHub.
ports:
  - container: 3000
    protocol: tcp
```

```console
$ sbx kit validate ./gh --json
{
  "reference": "./gh",
  "kind": "directory",
  "valid": true,
  "warnings": [
    "field \"agentInstructions.filename\" ignored: only used for kind \"sandbox\", not \"mixin\""
  ]
}
$ sbx kit inspect ./gh

  Name:           github-tools
  Kind:           mixin
  Schema:         v2

  Policies:
    Published:    1 ports

  Notices (1):
    - field "agentInstructions.filename" ignored: only used for kind "sandbox", not "mixin"
```

The kit is valid with one warning: a mixin doesn't choose the instruction file. `inspect` prints warnings under `Notices`. Neither command shows `requires`: it's checked when the mixin is composed onto an agent, and nothing is composed here.

**`kind: sandbox`** "defines a full agent. A root sandbox must declare a `sandbox:` block. A sandbox that uses `extends:` can inherit the parent image and omit its own `sandbox:` block" (from the docs). "`extends:` is sandbox-only. The parent must resolve to a sandbox kit. `mixins:` is also sandbox-only and accepted by the parser, but runtime composition support is pending." (from the docs)

### The sandbox block

`mybox` is a root sandbox kit: a plain shell with resource limits, a port and two volumes.

```yaml
schemaVersion: "2"
kind: sandbox
name: mybox
displayName: My box
sandbox:
  image: docker.io/docker/sandbox-templates:shell
  entrypoint: [bash]
  command:
    default: ["-lc", "echo ready"]
    interactive: ["-l"]
  resources:
    cpu: 2
    memory: 4g
agentInstructions:
  filename: AGENTS.md
  content: A plain shell.
ports:
  - container: 8080
    name: web
volumes:
  - path: /home/agent/.cache
    size: 2g
  - path: /home/agent/scratch
    type: tmpfs
    size: 256m
    mode: "0700"
```

| Field | Required | Description (from the docs) |
|---|---|---|
| `sandbox.image` | When `extends:` is omitted | "Docker image reference." |
| `sandbox.build` | No | "Build configuration. Runtime support is pending, so a kit with `build:` must also set `image:`." |
| `sandbox.entrypoint` | No | "Fixed process prefix as a string array. The first element is the agent binary." |
| `sandbox.command` | No | "Mode-specific argument tail. Use a list shorthand for `default`, or a mapping with `default` and `interactive`." |
| `sandbox.resources` | No | "Optional CPU, memory, and GPU constraints. Memory uses byte-size strings such as `4096m` or `4g`." |

"The effective command is `entrypoint` plus `command.default` for non-interactive launches, and `entrypoint` plus `command.interactive` for TTY sessions. If `interactive` is omitted, it falls back to `default`." (from the docs) So `mybox` runs `bash -lc "echo ready"` without a terminal and `bash -l` with one.

```console
$ sbx kit inspect ./mybox

  Name:           mybox
  Kind:           sandbox
  Schema:         v2
  Display:        My box
  Binary:         bash
  Template:       docker.io/docker/sandbox-templates:shell
  AI File:        AGENTS.md
  Run Options:    -lc echo ready

  Policies:
    Published:    1 ports
$ sbx kit inspect ./mybox --json
{
  "schemaVersion": "2",
  "kind": "sandbox",
  "name": "mybox",
  "displayName": "My box",
  "sandbox": {
    "image": "docker.io/docker/sandbox-templates:shell",
    "entrypoint": [
      "bash"
    ],
    "command": {
      "default": [
        "-lc",
        "echo ready"
      ],
      "interactive": [
        "-l"
      ]
    },
    "resources": {
      "cpu": 2,
      "memory": "4096m"
    }
  },
  "agentInstructions": {
    "filename": "AGENTS.md",
    "content": "A plain shell."
  },
  "volumes": [
    {
      "path": "/home/agent/.cache",
      "size": "2g"
    },
    {
      "path": "/home/agent/scratch",
      "type": "tmpfs",
      "size": "256m",
      "mode": "0700"
    }
  ],
  "ports": [
    {
      "container": 8080,
      "name": "web"
    }
  ]
}
```

- **`Binary`** is the first element of `entrypoint`, and **`Run Options`** the rest of the non-interactive command. **`Template`** is `sandbox.image`, and **`AI File`** is `agentInstructions.filename`.
- **`--json`** prints the parsed spec. `memory: 4g` came back as `"4096m"`: `sbx` normalizes the size to mebibytes. The volume sizes stay as written.

`sandbox.build` without an image is refused, with the reason:

```console
$ sbx kit validate ./built --json
{
  "reference": "./built",
  "kind": "directory",
  "valid": false,
  "error": "artifact: sandbox.build is accepted in the schema but not yet implemented — specify sandbox.image",
  "warnings": []
}
error: artifact validation failed
       artifact: sandbox.build is accepted in the schema but not yet implemented — specify sandbox.image
```

With `--json`, a failure prints the object, with `valid: false` and an `error` string, and then the error again on stderr.

"The agent's container image must provide" (from the docs):

- "A non-root `agent` user at UID 1000 with passwordless sudo."
- "A `/home/agent/` home directory owned by `agent`."
- "HTTP proxy environment variables (`HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`) preserved across sudo."
- "The agent binary, either baked in or installed with `setup.install`."

"Build on top of `docker/sandbox-templates:shell-docker` to get these base requirements." (from the docs)

`locked` and `security` validate, but `inspect` doesn't list them:

```yaml
schemaVersion: "2"
kind: sandbox
name: locked-box
locked: [sandbox.entrypoint]
security:
  privileged: true
sandbox:
  image: docker.io/docker/sandbox-templates:shell-docker
  entrypoint: [bash]
```

```console
$ sbx kit validate ./locked --json
{
  "reference": "./locked",
  "kind": "directory",
  "valid": true,
  "warnings": []
}
$ sbx kit inspect ./locked

  Name:           locked-box
  Kind:           sandbox
  Schema:         v2
  Binary:         bash
  Template:       docker.io/docker/sandbox-templates:shell-docker

  Policies:
    (none)
```

`locked: [sandbox.entrypoint]` stops a kit that `extends: locked-box` from replacing the entrypoint. `privileged: true` is what a `-docker` image needs to run Docker Engine inside. Read the spec itself when you review a kit: the summary leaves both out.

### Fork a built-in agent

"The most common variant is a fork of a built-in agent. Use `extends:` to inherit the parent's complete configuration and declare only the fields you want to change." (from the docs) This one runs Claude Code with approval prompts:

```yaml
schemaVersion: "2"
kind: sandbox
name: claude-safe
displayName: Claude Code (with approval prompts)
description: Claude Code in manual permission mode
extends: claude
sandbox:
  entrypoint: [claude, "--permission-mode", "manual"]
```

```console
$ sbx kit validate ./claude-safe && sbx kit inspect ./claude-safe
VALID: ./claude-safe (directory)

  Name:           claude-safe
  Kind:           sandbox
  Schema:         v2
  Display:        Claude Code (with approval prompts)
  Description:    Claude Code in manual permission mode
  Binary:         claude
  Run Options:    --permission-mode manual

  Policies:
    (none)
```

`Policies: (none)` counts only what this spec declares. At run time, "The child inherits the built-in image, credentials, network permissions, persistent volumes, settings, MCP integration, agent instructions, setup entries, and environment variables. Its `sandbox.entrypoint` replaces the inherited entrypoint." (from the docs) Launch it in place of the agent's name: `sbx run ./claude-safe`.

Replacing is the rule for the command too: "For a kit that uses `extends:`, `sandbox.command` replaces the full inherited argument tail, including flags after the binary in the parent's `sandbox.entrypoint`. It doesn't append to that tail. Define every argument the child needs. For example, a child of `claude` that adds `--settings` must also include `--dangerously-skip-permissions` to preserve that behavior." (from the docs)

```quiz
id: v2-extends-command
question: "A kit `extends: claude` and sets `sandbox.command: [\"--settings\", \"/home/agent/team.json\"]`. What does Claude Code run with?"
options:
  - text: "`claude --settings /home/agent/team.json`, and nothing else: the built-in's `--dangerously-skip-permissions` is gone"
    correct: true
  - text: "The built-in's flags plus `--settings /home/agent/team.json`"
    why: "`sandbox.command` replaces the whole inherited tail. It doesn't append."
  - text: "Only the built-in's flags: a child can't change the command"
    why: "It can, and it replaces the tail entirely."
  - text: "The build fails, because `command` needs `entrypoint`"
    why: "A child inherits the entrypoint's binary. `command` alone is valid."
explain: "To keep approval-free mode, the child has to list `--dangerously-skip-permissions` again next to `--settings`."
```

## Arguments

"A schema v2 kit can declare arguments and reference them anywhere in `spec.yaml` or under `files/` as `${{ kit.args.<name> }}`. Substitution happens before the spec is decoded." (from the docs) That includes the static files: a placeholder in `files/home/.config/tool.toml` is replaced too.

| Field | Description (from the docs) |
|---|---|
| Argument name | "Starts with a letter or underscore and contains only letters, digits, underscores, and hyphens." |
| `default` | "String to use when the caller supplies no value. Mutually exclusive with `required: true`." |
| `required` | "Set to `true` when the caller must supply a value. Mutually exclusive with `default`." |
| `description` | "Optional help text shown when a required value is missing." |
| `enum` | "Optional list of accepted values. Mutually exclusive with `pattern`." |
| `pattern` | "Optional Go RE2 regular expression matched against the complete value. Mutually exclusive with `enum`." |

"Each argument must declare either `default`, including an empty-string default, or `required: true`." (from the docs) Every rule in the table is checked, and each has its own message:

```console
$ sbx kit validate ./badarg
error: spec.yaml: args["9lives"] is not a valid argument name (must start with a letter or underscore, followed by letters, digits, underscores, or hyphens); artifact validation failed
$ sbx kit validate ./nodef --json
{
  "reference": "./nodef",
  "kind": "directory",
  "valid": false,
  "error": "spec.yaml: args[\"v\"] must declare either a default or required: true",
  "warnings": []
}
error: artifact validation failed
       spec.yaml: args["v"] must declare either a default or required: true
$ sbx kit validate ./both --json
{
  "reference": "./both",
  "kind": "directory",
  "valid": false,
  "error": "spec.yaml: args[\"a\"] declares both a default and required: true; an argument with a default is never required",
  "warnings": []
}
error: artifact validation failed
       spec.yaml: args["a"] declares both a default and required: true; an argument with a default is never required
$ sbx kit validate ./both2
error: spec.yaml: args["b"] declares both enum and pattern; an exact set of values makes a pattern redundant; artifact validation failed
```

`both` declared two bad arguments, `a` with a default and `required`, and `b` with an `enum` and a `pattern`. Only `a` was reported: validation stops at the first error. `both2` holds `b` alone and gets its own message.

Two errors come from the placeholders. A required argument with no value:

```yaml
schemaVersion: "2"
kind: mixin
name: bad5
args:
  target:
    required: true
    description: Build target
environment:
  variables:
    TARGET: "${{ kit.args.target }}"
```

```console
$ sbx kit validate ./bad5
error: kit "./bad5" requires an argument: target (spec.yaml:5): Build target; supply it and re-run: --kit-arg target=<value>; artifact validation failed
  try: sbx kit validate --help
$ sbx kit validate ./bad5 --kit-arg target=linux
VALID: ./bad5 (directory)
```

The message names the argument, the line that declares it (`spec.yaml:5`), the `description`, and the flag that fixes it. And a placeholder for an argument nobody declared, `X: "${{ kit.args.missing }}"`:

```console
$ sbx kit validate ./bad6
error: kit "./bad6" references an argument it does not declare: missing (spec.yaml:6); this is a bug in the kit: every ${{ kit.args.name }} must be declared in its args: block; only the kit's author can fix it; artifact validation failed
  try: sbx kit validate --help
```

"Only the kit's author can fix it": no flag supplies an undeclared argument.

### Pass arguments

"Use `--kit-arg name=value` for every kit declaring that argument, or prefix with the kit's `name` to target one kit. Scoped values override shared values" (from the docs):

```console
$ sbx run ./my-agent --kit ./my-mixin --kit-arg channel=stable \
    --kit-arg my-mixin.channel=beta
```

`channel=stable` goes to every kit that declares `channel`; `my-mixin` gets `beta`. The prefix is the kit's `name:` field, not its directory. `validate` and `inspect` take the same flags, so you can see a value land before any sandbox exists. A value outside the `enum`, outside the `pattern`, or for an argument no kit declares, is refused:

```console
$ sbx kit validate ./lint-tools --kit-arg mode=wrong
error: kit "./lint-tools" rejected a value: mode (spec.yaml:8): "wrong" is not one of "check", "fix"; the kit declares what this argument accepts at the listed line; artifact validation failed
  try: sbx kit validate --help
$ sbx kit validate ./lint-tools --kit-arg rules=v3
error: kit "./lint-tools" rejected a value: rules (spec.yaml:11): "v3" does not match pattern "^[0-9]+$"; the kit declares what this argument accepts at the listed line; artifact validation failed
  try: sbx kit validate --help
$ sbx kit validate ./lint-tools --kit-arg colour=red
error: --kit-arg colour: no kit declares this argument (available: mode, rules); artifact validation failed
  try: sbx kit validate --help
```

`inspect --json` shows the substituted spec. With `mode=fix`, `LINT_MODE` is `fix`, and `rules-version` keeps the default `3`:

```console
$ sbx kit inspect ./lint-tools --kit-arg mode=fix --json
{
  "schemaVersion": "2",
  "kind": "mixin",
  "name": "lint-tools",
  "version": "1.0.0",
  "displayName": "Lint tools",
  "description": "A linter with the team's rules",
  "args": {
    "mode": {
      "default": "check",
      "enum": [
        "check",
        "fix"
      ]
    },
    "rules": {
      "default": "3",
      "description": "Rule set version",
      "pattern": "^[0-9]+$"
    }
  },
  "agentInstructions": {
    "content": "Run `shellcheck` on every shell script you change."
  },
  "permissions": {
    "network": {
      "allow": [
        "rules.example.com",
        "*.lint.example.com:443"
      ],
      "deny": [
        "telemetry.lint.example.com"
      ]
    }
  },
  "credentials": [
    {
      "service": "lintapi",
      "description": "Lint rules API",
      "apiKey": {
        "name": "LINT_TOKEN",
        "proxyManaged": true,
        "inject": [
          {
            "domain": "rules.example.com",
            "header": "Authorization",
            "format": "Bearer %s"
          }
        ]
      }
    }
  ],
  "environment": {
    "variables": {
      "LINT_MODE": "fix"
    }
  },
  "setup": {
    "install": [
      {
        "command": "apt-get install -y --no-install-recommends shellcheck",
        "description": "Install shellcheck"
      }
    ],
    "startup": [
      {
        "command": [
          "sh",
          "-c",
          "echo started \u003e\u003e /tmp/lint.log"
        ],
        "background": true
      }
    ],
    "files": [
      {
        "path": "/home/agent/.config/lint/rules-version",
        "content": "3",
        "onlyIfMissing": true
      }
    ]
  },
  "files": [
    {
      "relativePath": ".config/lint/rules.json",
      "target": "home",
      "mode": 420,
      "content": "eyJzdHJpY3QiOiB0cnVlfQo=",
      "size": 17
    },
    {
      "relativePath": ".lintignore",
      "target": "workspace",
      "mode": 420,
      "content": "dmVuZG9yLwo=",
      "size": 8
    }
  ]
}
```

The rest of this output is read in the next section. For arguments, two lines matter: `"LINT_MODE": "fix"` and `"content": "3"`. (The `>>` in the startup command prints as `\u003e\u003e`: the JSON encoder writes `<`, `>` and `&` as Unicode escapes, and any JSON parser reads them back as the same characters.)

`--kit-args-file <FILE>` "reads `name=value` entries, ignoring blank lines and `#` comments. Later files override earlier files; `--kit-arg` overrides files. For repeated CLI keys, the last value wins." (from the docs) This file has a comment, a shared value, a blank line and a scoped value:

```console
$ printf "# team defaults\nmode=fix\n\nlint-tools.rules=4\n" > team.args && sbx kit inspect ./lint-tools --kit-args-file team.args --json | grep -E "LINT_MODE|rules-version" -A1
      "LINT_MODE": "fix"
    }
--
        "path": "/home/agent/.config/lint/rules-version",
        "content": "4",
```

`printf` writes the four lines (`\n` is a newline). `grep -A1` prints each matching line and the one after it, and `--` separates the two groups. Both values arrived, and the comment and the blank line were skipped. A line without `=` is an error, with the file and line number:

```console
$ printf "mode fix\n" > c.args; sbx kit validate ./lint-tools --kit-args-file c.args
error: c.args:1: kit argument "mode fix" must be in name=value form
  try: sbx kit validate --help
```

The precedence rules, tried one at a time:

```console
$ sbx kit inspect ./lint-tools --kit-arg mode=fix --kit-arg mode=check --json | grep LINT_MODE
      "LINT_MODE": "check"
$ printf "mode=fix\n" > a.args; printf "mode=check\n" > b.args; sbx kit inspect ./lint-tools --kit-args-file a.args --kit-args-file b.args --json | grep LINT_MODE; sbx kit inspect ./lint-tools --kit-args-file a.args --kit-arg mode=check --json | grep LINT_MODE
      "LINT_MODE": "check"
      "LINT_MODE": "check"
$ sbx kit inspect ./lint-tools --kit-arg mode=fix --kit-arg lint-tools.mode=check --json | grep LINT_MODE
      "LINT_MODE": "check"
$ sbx kit inspect ./lint-tools --kit-arg lint-tools.mode=check --kit-arg mode=fix --json | grep LINT_MODE
      "LINT_MODE": "check"
$ printf "lint-tools.mode=check\n" > s.args; sbx kit inspect ./lint-tools --kit-args-file s.args --kit-arg mode=fix --json | grep LINT_MODE
      "LINT_MODE": "check"
```

1. Two `--kit-arg mode=` flags: the last one won.
2. Two files: the later file won. A file and a flag: the flag won.
3. A shared and a scoped flag: the scoped one won, whether it came first or last.
4. A scoped value in a file and a shared value on the command line: the scoped value still won. Scope is decided first, then the source.

"Argument values can remain in shell history and are stored unencrypted in argument files." (from the docs) "Don't use kit arguments for API tokens, passwords, or other secrets. Use Credentials to provide sensitive values to a sandbox." (from the docs)

### Quote placeholders

"Argument values are strings, but substitution happens before YAML decoding. Quote a placeholder in a string-valued field so a value such as `1.20` isn't decoded as a number." (from the docs) This kit leaves its placeholder bare:

```yaml
schemaVersion: "2"
kind: mixin
name: num
args:
  v:
    default: "1.20"
environment:
  variables:
    GO_VERSION: ${{ kit.args.v }}
```

`sbx` 0.46.0 kept every value it was given as a string, even ones that would be YAML syntax:

```console
$ sbx kit validate ./num --json
{
  "reference": "./num",
  "kind": "directory",
  "valid": true,
  "warnings": []
}
$ sbx kit inspect ./num --json | grep -A2 variables
    "variables": {
      "GO_VERSION": "1.20"
    }
$ sbx kit inspect ./num --kit-arg "v=x: y" --json
{
  "schemaVersion": "2",
  "kind": "mixin",
  "name": "num",
  "args": {
    "v": {
      "default": "1.20"
    }
  },
  "environment": {
    "variables": {
      "GO_VERSION": "x: y"
    }
  }
}
$ sbx kit inspect ./num --kit-arg "v=[1, 2]" --json
{
  "schemaVersion": "2",
  "kind": "mixin",
  "name": "num",
  "args": {
    "v": {
      "default": "1.20"
    }
  },
  "environment": {
    "variables": {
      "GO_VERSION": "[1, 2]"
    }
  }
}
$ sbx kit inspect ./num --kit-arg v= --json | grep -A2 variables
    "variables": {
      "GO_VERSION": ""
    }
```

`1.20` kept its trailing zero, and `x: y` and `[1, 2]` didn't become a mapping or a list. `v=` gives the empty string. Quote the placeholder anyway, as the docs say: that behavior isn't in the spec, and the kit may meet an `sbx` that decodes it the other way.

```quiz
id: v2-arg-precedence
question: "`team.args` holds `lint-tools.mode=fix`. You run `sbx kit inspect ./lint-tools --kit-args-file team.args --kit-arg mode=check --json`. What is `LINT_MODE`?"
options:
  - text: "`fix`: a value scoped to the kit beats a shared one, even when the shared one is on the command line"
    correct: true
  - text: "`check`: `--kit-arg` overrides files"
    why: "That rule compares values of the same scope. The lab's run printed `fix` over a shared flag: scope comes first."
  - text: "An error: the same argument is set twice"
    why: "Repeats and overlaps are resolved, not refused."
  - text: "`check`, the kit's default"
    why: "Both sources set a value, so the default isn't used."
explain: "Scoped values override shared ones. Among values of the same scope, a flag beats a file, a later file beats an earlier one, and the last repeated flag wins."
```

## The behavior blocks

"A kit also declares behavior blocks such as `agentInstructions`, `permissions`, `ports`, `credentials`, `environment`, `setup`, and `volumes`." (from the docs)

### Agent instructions

| Field | Description (from the docs) |
|---|---|
| `filename` | "AI profile filename. Meaningful for `kind: sandbox`; ignored with a warning for `kind: mixin`." |
| `content` | "Markdown instructions. For a sandbox, inlined into the profile. For a mixin, written to kit memory." |

"For mixins, the engine writes `content` to `<dir-of-AI-file>/kits-memory/<kit-name>.md` and adds a `## Kits` pointer section to the base AI file. This keeps each mixin's instructions in a separate file." (from the docs) So `lint-tools` lands in `kits-memory/lint-tools.md`, named by the kit's `name`.

"The generated profile lives in the parent directory of the mounted workspace inside the sandbox. It sits outside the mount and doesn't replace an instruction file in the project." (from the docs) Your repository's own `CLAUDE.md` or `AGENTS.md` stays as it is.

### Credentials

"A kit declares the credentials it needs and how the proxy injects them into outbound requests. It does not declare a host discovery source. The user provides the value through the secret store or the first-run prompt, and a credential binding authorizes its use. A kit can't read arbitrary host environment variables or files." (from the docs) The configuration lesson covered bindings; this is the kit's side.

| Field | Description (from the docs) |
|---|---|
| `service` | "Credential identifier, matched against the value stored with `sbx secret set`. Lowercase kebab-case." |
| `description` | "Optional. Shown to the user when approving a binding." |
| `required` | "Marks the credential as essential to the agent. If it has no binding, `sbx` warns and starts with the credential withheld. Default `false`." |
| `provider` | "Reserved for a provider registry. Accepted with a warning and no runtime effect." |
| `apiKey` | "API-key injection" |
| `oauth` | "OAuth interception" |

"Each service must declare `apiKey`, `oauth`, or both. When both resolve at runtime, the API key takes precedence and OAuth acts as the fallback." (from the docs)

`apiKey`:

| Field | Description (from the docs) |
|---|---|
| `name` | "Environment variable name for the credential (for example, `ANTHROPIC_API_KEY`)." |
| `proxyManaged` | "If `true`, `sbx` sets `name` inside the container to the `proxy-managed` sentinel. Default `false`." |
| `inject[].domain` | "Domain to inject the credential into. Must also be allowed in `permissions.network`." |
| `inject[].header` | "HTTP header the proxy sets (for example, `x-api-key`, `Authorization`)." |
| `inject[].format` | "Header value format, with one `%s` placeholder (for example, `"%s"` or `"Bearer %s"`). Mutually exclusive with `scheme`." |
| `inject[].scheme` | "Shorthand for common auth schemes. `bearer` expands to `Authorization: Bearer %s`; `basic` requires `username`. Mutually exclusive with `format`." |
| `inject[].username` | "Username for HTTP Basic auth, for example `x-access-token` for Git over HTTPS." |

`lint-tools` wrote `scheme: bearer`, and the JSON above shows what it expanded to: `"header": "Authorization"` and `"format": "Bearer %s"`. So inside the sandbox `LINT_TOKEN` is `proxy-managed`, and a request to `rules.example.com` leaves with `Authorization: Bearer <the real token>`. Writing both forms is an error:

```console
$ sbx kit validate ./bad4
error: artifact: credentials[0].apiKey.inject[0]: 'scheme' and 'format' are mutually exclusive; artifact validation failed
```

`oauth` is for agents that log in with OAuth, such as Claude Code: "the proxy intercepts token responses and replaces real tokens with sentinels, then swaps the real token back in on outbound requests. By default, the token never enters the sandbox. Setting `passthrough: true` opts out of sentinel masking and sends the real token response into the sandbox." (from the docs)

| Field | Description (from the docs) |
|---|---|
| `tokenEndpoint.host` / `path` | "The OAuth token endpoint the proxy intercepts." |
| `sentinels.accessToken` / `refreshToken` | "Sentinel values written into the container in place of the real tokens." |
| `credentialFile.path` | "Where to write the credential file inside the container (`~` expands)." |
| `credentialFile.structure` | "Declarative JSON shape. Supports `{{.AccessToken}}`, `{{.RefreshToken}}`, `{{.ExpiresAt}}`, and `{{.Scopes}}`." |
| `credentialFile.template` | "Go template. Supports `{{.AccessToken}}`, `{{.RefreshToken}}`, `{{.ExpiresAt}}`, `{{.Scopes}}`, and `{{.ScopesJSON}}`." |
| `resourceHosts` | "API hosts where the proxy attaches the token on outbound requests, distinct from the token endpoint host." |
| `skipIfEnv` | "Accepted for compatibility, but ignored for schema v2. A v2 binding is authoritative instead of host environment variables." |
| `responseFields` | "Overrides the default field names the proxy reads from the token response." |
| `passthrough` | "If `true`, the proxy passes the token response through unchanged instead of replacing the tokens with sentinels." |

"`credentialFile.structure` provides a declarative alternative to `credentialFile.template`. The engine renders it as well-formed JSON. If both fields are set, `structure` takes precedence." (from the docs)

### Network

"Network egress is declared under `permissions.network`. Credentials no longer carry their own domain mapping. The proxy injects a credential only into the domains its `apiKey.inject` lists, and every domain the sandbox reaches must be allowed here." (from the docs) That is why `lint-tools` lists `rules.example.com` twice: once to allow it, once to inject into it.

- **`permissions.network.allow`**: "Domains the sandbox can reach."
- **`permissions.network.deny`**: "Domains the sandbox is blocked from reaching. Deny takes precedence over allow, including across composed kits." (from the docs)

So `telemetry.lint.example.com` stays blocked, even though `*.lint.example.com:443` matches it, and even if another kit allows it.

| Pattern | Example | Status (from the docs) |
|---|---|---|
| Exact host | `api.example.com` | Enforced |
| Exact host and port | `api.example.com:8080` | Enforced |
| Single-label wildcard | `*.example.com` | Enforced |
| Multi-label wildcard | `**.example.com` | Parsed; enforcement pending |
| Port range | `api.example.com:80-443` | Parsed; enforcement pending |
| Port wildcard | `api.example.com:*` | Parsed; enforcement pending |
| CIDR | `10.0.0.0/8` | Parsed; enforcement pending |

"Parsed; enforcement pending" means the kit validates, but the rule doesn't filter anything yet. `*.example.com` matches one label, so `a.example.com` but not `a.b.example.com`.

"In v1 this was the `network:` block (`allowedDomains` / `deniedDomains`, plus `serviceDomains` / `serviceAuth`). In v2, those fields are decode errors." (from the docs)

```console
$ sbx kit validate ./bad1
error: artifact: invalid spec.yaml: yaml: unmarshal errors:   line 4: field network not found in type spec.specFileV2; artifact validation failed
```

`bad1` has `schemaVersion: "2"` and a v1 `network:` block. The v2 decoder (`spec.specFileV2`) has no `network` field and rejects unknown ones, so a misspelled field fails the same way.

### Ports

| Field | Description (from the docs) |
|---|---|
| `container` | "Container port, 1 to 65535." |
| `protocol` | "`tcp` or `udp`. Empty publishes one family" |
| `name` | "Optional label surfaced by tools that list published port bindings." |

"Host ports are allocated ephemerally. Leave `protocol` empty unless the service listens on IPv6: an empty value publishes IPv4 only (`127.0.0.1`), which is what a service bound to `0.0.0.0` needs, while `tcp` publishes both `127.0.0.1` and `::1`, and a client arriving over `::1` is accepted and then reset if nothing in the sandbox is listening there. Users can pin host ports with `sbx ports --publish <host>:<container>`." (from the docs) The `github-tools` mixin above set `protocol: tcp` on port 3000. If its service listens only on IPv4, a browser that tries `localhost` over `::1` first gets a connection reset.

### Environment

`environment.variables` is "Key-value pairs set directly in the container." (from the docs) "Do not set `DASH_`, `SBX_`, or `DOCKER_` variables, and avoid overriding `HOME`, `USER`, `SHELL`, `PATH`, `LD_PRELOAD`, and `LD_LIBRARY_PATH`. The runtime reserves these names and may override them." (from the docs) Validation doesn't enforce that:

```yaml
schemaVersion: "2"
kind: mixin
name: reserved
environment:
  variables:
    SBX_FOO: "1"
    PATH: /opt/bin
```

```console
$ sbx kit validate ./reserved --json
{
  "reference": "./reserved",
  "kind": "directory",
  "valid": true,
  "warnings": []
}
```

Valid, with no warning. At run time the runtime may overwrite both, and a `PATH` of `/opt/bin` alone would hide every system command if it survived. To add a directory to `PATH`, use the shell initialization file below.

### Setup, and the order everything lands in

"When a sandbox is created, kit content is applied in this order" (from the docs):

1. "Network permissions and environment variables."
2. "Static files under `files/home/`."
3. "`setup.install` commands, in declaration order."
4. "`setup.files` entries."
5. "`setup.startup` commands are registered for each sandbox start."
6. "Static files under `files/workspace/`, after the workspace is ready. With `--clone`, this means after the repository has been cloned."

"For stacked kits, entries in each stage are applied in `--kit` order. An install command can consume a bundled file from `files/home/`, but not one from `files/workspace/` or `setup.files`, because those files land later." (from the docs) Every kit runs step 1, then every kit runs step 2, and so on.

`sbx kit add` is narrower. It "recreates the sandbox rather than modifying it in place. It supports mixin kits limited to `environment.variables`, `setup.install`, and `permissions.network.allow`, which follow the same order as sandbox creation. It rejects a kit that declares static files, `setup.startup`, or `setup.files`. To use those fields, recreate the sandbox with the kit." (from the docs) `lint-tools` has all three, so it goes in with `--kit` when a sandbox is created, not with `sbx kit add`.

**`install`** "Runs synchronously when a kit is applied, either during sandbox creation or through `sbx kit add`. Shell strings are passed to `sh -c`." (from the docs)

| Field | Default | Description (from the docs) |
|---|---|---|
| `command` | n/a | "Shell command string." |
| `user` | `"0"` | "User to run as. `"0"` = root." |
| `description` | n/a | "Human-readable description." |

"Kit install commands start in the template image's configured `WORKDIR`. Docker-provided templates use `/home/agent/workspace`, which isn't necessarily the primary workspace in a direct-mounted or clone-mode sandbox. Don't rely on the current directory to locate workspace files. Use absolute paths for bundled assets from `files/home/`." (from the docs)

**`startup`** "Runs at every sandbox start. String array, not interpreted by a shell." (from the docs) `lint-tools` wraps its redirect in `[sh, -c, "…"]` for that reason: without a shell, `>>` would be passed to `echo` as an argument.

| Field | Default | Description (from the docs) |
|---|---|---|
| `command` | n/a | "Command and args as a string array." |
| `user` | `"1000"` | "User to run as. `"1000"` = agent." |
| `background` | `false` | "Block later startup commands until this command finishes. Set to `true` to let later commands run without waiting." |
| `description` | n/a | "Human-readable description." |

Startup commands "run before the agent attaches, with no terminal connected, so they can't prompt the user (for example, an interactive `aws login` will hang or fail). They also don't gate the agent's entrypoint: the agent launches once startup commands have been dispatched, regardless of `background`." (from the docs) `background: false` orders startup commands among themselves; it never delays the agent. "Use `setup.files` for any value that needs to land on disk before the agent runs." (from the docs)

"Startup commands must be idempotent. They run on every sandbox start and replay on container restarts, so a command that fails or misbehaves on a second invocation breaks the restart path. Guard work with existence checks, use upserts instead of inserts, and prefer commands that converge to the same end state regardless of how many times they run." (from the docs) `echo started >> /tmp/lint.log` is safe to repeat: it appends a line each time. A `createdb app` would fail on the second start; `createdb app 2>/dev/null || true`, or a check first, wouldn't.

**`files`**: "Files written at sandbox start, with runtime substitution." (from the docs)

| Field | Default | Description (from the docs) |
|---|---|---|
| `path` | n/a | "Absolute container path." |
| `content` | n/a | "File content. `${WORKDIR}` expands to the workspace path." |
| `mode` | `"0644"` | "File permissions in octal." |
| `onlyIfMissing` | `false` | "Skip if the file already exists." |

`${WORKDIR}`, with no `kit.args.`, is filled in by the runtime, when the workspace path is known. A relative `path` is refused:

```console
$ sbx kit validate ./bad7
error: commands: initFiles[0].path must be absolute (got "relative/file"); artifact validation failed
```

The message calls `setup.files` by its v1 name, `commands.initFiles`, as `inspect` did. "The runtime writes these files as the agent user with UID 1000. The target path must be writable by that user. To write to a root-owned path such as `/etc`, use an `install` command, which runs as root by default. Set ownership in the install command if the agent needs to modify the file later." (from the docs)

`onlyIfMissing: true` on `rules-version` means a user who edits the file keeps the edit across restarts. Without it, each start writes the kit's value again.

**Shell initialization and service logs.** "With Docker templates, append shell initialization to `/etc/sandbox-persistent.sh` in an install command. Keep existing content and omit completion scripts: interactive and non-interactive Bash commands source this file. For a background service, redirect startup output to a file and read it with `sbx exec`. Use `background: true` instead of a trailing `&`." (from the docs) The place for a `PATH` change is an install line such as `echo 'export PATH=/opt/lint/bin:$PATH' >> /etc/sandbox-persistent.sh`: it appends with `>>` and doesn't replace the file.

### Static files

```text
my-kit/files/
├── home/       → /home/agent/
└── workspace/  → primary workspace path
```

"Parent directories are created automatically. Existing files are overwritten. Absolute paths and path-traversal sequences (`../../`) are rejected." (from the docs) "Static files can supply linter settings, helper scripts, or agent skills. For example, a Claude Code project skill belongs at `files/workspace/.claude/skills/<NAME>/SKILL.md`." (from the docs)

The `files` array at the end of the `inspect --json` output is the `files/` tree, read into the spec:

- **`relativePath`** is the path under `home/` or `workspace/`, and **`target`** says which.
- **`mode: 420`** is decimal for octal `0644`: `6×64 + 4×8 + 4 = 420`.
- **`content`** is the file, base64-encoded, and **`size`** its length in bytes.

```console
$ echo eyJzdHJpY3QiOiB0cnVlfQo= | base64 -d
{"strict": true}
```

17 bytes, with the newline. `Files: 1 home, 1 workspace` in the summary counts these two entries.

### Volumes

| Field | Description (from the docs) |
|---|---|
| `path` | "Required absolute container path." |
| `type` | "Empty for a block-backed volume, or `tmpfs` for RAM-backed storage." |
| `size` | "Optional byte-size string." |
| `mode` | "Optional octal permissions." |

"Volumes are applied only when a sandbox is created. `sbx kit add` cannot attach volumes to a running container." (from the docs) In `mybox`, `/home/agent/.cache` keeps up to 2 GB on disk, and `/home/agent/scratch` is 256 MB of RAM that only the agent can open (`0700`) and that is empty after every restart.

### Two recipes from the docs

**An internal CA certificate.** "Put each PEM-encoded root certificate under `files/home/` with a `.crt` extension." (from the docs)

```yaml
schemaVersion: "2"
kind: mixin
name: internal-ca
setup:
  install:
    - command: "install -m 0644 /home/agent/internal-ca.crt /usr/local/share/ca-certificates/internal-ca.crt && update-ca-certificates"
      user: "0"
```

The order makes it work: `files/home/` lands in step 2, before `install` in step 3. `install -m 0644` copies the file with that mode, and `update-ca-certificates` rebuilds the system bundle from `/usr/local/share/ca-certificates/`, which only reads `.crt` files. "For several CAs, install every certificate before running `update-ca-certificates`." (from the docs) The publishing section below does the same thing by hand, for the same reason.

**Paths the built-in agents manage.** "Built-in agent kits reserve the following paths for sandbox setup. … Don't target them with static files, `setup.files`, or install commands. Later setup can replace your content or depend on settings that your file removes." (from the docs) `~` is `/home/agent`:

| Built-in agent kit | Managed configuration paths (from the docs) |
|---|---|
| `claude` | `~/.claude.json`, `~/.claude/settings.json`, `~/.claude/.config.json` |
| `codex` | `~/.codex/config.toml` |
| `copilot` | `~/.copilot/config.json` |
| `cursor` | `~/.cursor/cli-config.json` |
| `devin` | `~/.config/devin/config.json`, `~/.config/devin/mcp_config.json` |
| `gemini` | `~/.gemini/settings.json` |
| `kiro` | `~/.kiro/settings/mcp.json` |
| `opencode` | `~/.config/opencode/opencode.json` |

"Use separate settings files when supported: Claude Code accepts `--settings`, and OpenCode reads `OPENCODE_CONFIG`. Don't use `setup.startup` for settings the agent must read during initialization; startup commands don't gate the entrypoint." (from the docs)

```quiz
id: v2-setup-order
question: "A mixin ships `files/workspace/tools/setup.sh` and runs it from `setup.install` with `sh /home/agent/workspace/tools/setup.sh`. Creation fails with `No such file or directory`. Why?"
options:
  - text: "Workspace files land last, after the workspace is ready; install commands run earlier, and can only use files from `files/home/`"
    correct: true
  - text: "Install commands run as the agent, who can't read the workspace"
    why: "They run as root (`\"0\"`) by default."
  - text: "`sh` isn't allowed; install commands must be arrays"
    why: "Install commands are shell strings passed to `sh -c`. Startup commands are the arrays."
  - text: "Static files are only copied by `sbx kit add`"
    why: "They're copied at creation. `sbx kit add` rejects a kit that has them."
explain: "The order is network and environment, `files/home/`, install, `setup.files`, startup, and `files/workspace/` last. Ship the script under `files/home/` and call it by absolute path."
```

## Pack, push and pull

### Pack a ZIP

```console
$ sbx kit pack --help
EXPERIMENTAL: this command may change or be removed in future releases.

Validate and package a kit artifact directory as a ZIP file.

The directory must contain a valid spec.yaml and an optional files/ directory.

Usage:
  sbx kit pack DIRECTORY [flags]

Flags:
  -h, --help            help for pack
  -o, --output string   Output ZIP file path (default: <name>.zip)

Global Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging
$ sbx kit pack ./lint-tools -o lint-tools.zip && ls -l lint-tools.zip
Packed artifact to lint-tools.zip
-rw-rw-rw- 1 root root 1635 Sep 29 04:24 lint-tools.zip
$ sbx kit validate ./lint-tools.zip && sbx kit inspect ./lint-tools.zip | head -n 12
VALID: ./lint-tools.zip (zip)

  Name:           lint-tools
  Kind:           mixin
  Schema:         v2
  Display:        Lint tools
  Description:    A linter with the team's rules

  Arguments:
    mode:         default "check", one of "check", "fix"
    rules:        Rule set version (default "3", matching ^[0-9]+$)

  Policies:
```

`pack` validates first ("Validate and package a kit artifact directory as a ZIP file", from the help), so a broken kit never becomes a ZIP. Without `-o`, the file is named after the kit's `name:`:

```console
$ rm -f lint-tools.zip; sbx kit pack ./lint-tools; ls *.zip
Packed artifact to lint-tools.zip
lint-tools.zip
lt.zip
```

(`lt.zip` is another pack of the same directory, made with `-o lt.zip`.) Inside, the ZIP is the directory:

```console
$ sbx kit pack ./lint-tools -o lt.zip >/dev/null && unzip -l lt.zip
Archive:  lt.zip
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  1980-00-00 00:00   files/
        0  1980-00-00 00:00   files/home/
        0  1980-00-00 00:00   files/home/.config/
        0  1980-00-00 00:00   files/home/.config/lint/
       17  2026-09-29 05:38   files/home/.config/lint/rules.json
        0  1980-00-00 00:00   files/workspace/
        8  2026-09-29 05:38   files/workspace/.lintignore
     1082  2026-09-29 05:39   spec.yaml
---------                     -------
     1107                     8 files
```

The files keep their modification times. The directories have none, and `unzip` prints the ZIP format's zero date, `1980-00-00`. A ZIP is the way to hand a kit to someone by file, but it has one limit that matters later: "ZIP kits can't carry verifiable signatures." (from the docs)

### Push needs HTTPS

```console
$ sbx kit push --help
EXPERIMENTAL: this command may change or be removed in future releases.

Package and push a kit artifact directory to an OCI registry.

The directory must contain a valid spec.yaml. The reference should be
in the format "registry/repo:tag" (e.g., "ghcr.io/myorg/my-plugin:1.0").

The OCI artifact format is selected from the kit's spec.yaml:
  schemaVersion: "1"  → legacy ZIP-based artifact
  schemaVersion: "2"  → v2 tar+gzip layer with the spec in the manifest
                        config blob and standard OCI annotations (so
                        distribution tooling can read kit metadata
                        without pulling layers)

With --sign, the pushed manifest is signed and the Sigstore bundle is
attached to the kit as an OCI referrer. Signing is keyless (Fulcio +
Rekor) unless --key is given for key-based signing.

Every push also attaches a SLSA provenance attestation as an OCI
referrer, recording the kit's content digests, the declared sandbox
image, and the source git commit when the directory is a working tree.
The provenance is unsigned unless --sign is given, in which case it is
signed as a DSSE in-toto attestation with the same identity or key.

Authentication: the Docker Hub session from sbx login and sbx registry
secrets (sbx secret set --registry) take priority, falling back to the
Docker credential store.

Usage:
  sbx kit push DIRECTORY REFERENCE [flags]

Flags:
  -h, --help                         help for push
      --identity-token string        OIDC identity token for keyless signing; defaults to the ambient CI provider, then an interactive browser login
      --identity-token-file string   File holding the OIDC identity token; keeps it out of the process arguments
      --key string                   Private key for key-based signing (PEM); omit for keyless signing
      --sign                         Sign the pushed kit and attach the signature as an OCI referrer
      --tlog-upload                  Upload the keyless signature to the Rekor transparency log; set false for private kits (default true)

Global Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging
```

The help describes the whole format, and the rest of this section checks it piece by piece. The first try, at the lab's plain-HTTP registry on port 5000, fails:

```console
$ sbx kit push ./lint-tools localhost:5000/lab/lint-tools:1.0.0
error: push config blob: Post "https://localhost:5000/v2/lab/lint-tools/blobs/uploads/": http: server gave HTTP response to HTTPS client
```

`sbx` always speaks HTTPS. Docker Engine treats a registry on `127.0.0.0/8` as insecure and talks plain HTTP to it; `sbx` doesn't, and `push` has no flag to allow it. `pull`'s help says so outright: "The registry must support HTTPS." So the lab needs a registry with a certificate, and `sbx` has to trust it.

These commands ran in the lab. The certificate commands and `sbx` ran in the `sbx` container, in `/work/tls`; the registry and `curl` ran on the node. The container uses the node's network (`--network host`), so `localhost:5443` is the same port for both. First a private certificate authority, and a certificate it signs for `localhost`:

```console
$ cd /work/tls && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj "/CN=Lab CA" -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign -keyout ca.key -out ca.crt 2>&1 | grep -v "^[.+*-]*$"; ls
ca.crt
ca.key
$ cd /work/tls && openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=localhost" -keyout server.key -out server.csr 2>&1 | grep -v "^[.+*-]*$"; printf "subjectAltName=DNS:localhost,IP:127.0.0.1\n" > san.ext; openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -extfile san.ext -out server.crt; ls
Certificate request self-signature ok
subject=CN=localhost
ca.crt
ca.key
ca.srl
san.ext
server.crt
server.csr
server.key
$ cd /work/tls && openssl x509 -in server.crt -noout -subject -issuer -ext subjectAltName
subject=CN=localhost
issuer=CN=Lab CA
X509v3 Subject Alternative Name: 
    DNS:localhost, IP Address:127.0.0.1
```

- **`openssl req -x509`** makes a self-signed certificate instead of a request: the CA's own. `-newkey ec -pkeyopt ec_paramgen_curve:P-256` generates a P-256 key for it, `-nodes` leaves the key unencrypted, `-days 30` sets the expiry, and `-subj "/CN=Lab CA"` names it without prompting.
- **`-addext basicConstraints=critical,CA:TRUE`** marks it as a CA, and **`keyUsage=critical,keyCertSign`** says its key signs certificates. Those are the two extensions a CA certificate carries.
- **`openssl req -newkey`** without `-x509` makes the server's key and a certificate signing request, `server.csr`. "Certificate request self-signature ok" is `openssl x509 -req` checking that request.
- **`openssl x509 -req … -CA ca.crt -CAkey ca.key`** signs the request with the CA. `-CAcreateserial` creates `ca.srl` to number the certificates, and `-extfile san.ext` adds the subject alternative names. Current TLS clients match a host name against these names, not the `CN`, so `DNS:localhost` is what makes `localhost:5443` valid. `IP:127.0.0.1` covers the address.
- **`grep -v "^[.+*-]*$"`** hides the progress lines of dots and pluses that key generation prints.
- The last command prints the result: the subject, the issuer (the lab's CA) and the two names.

Then a registry that serves the certificate. `registry:3` reads its TLS settings from environment variables:

```console
$ docker run -d --name tlsreg -p 5443:5443 -v /home/learner/sbx/work/tls:/certs:ro -e REGISTRY_HTTP_ADDR=0.0.0.0:5443 -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/server.crt -e REGISTRY_HTTP_TLS_KEY=/certs/server.key registry:3 | cut -c1-12
4f7dc4fa6c67
$ curl -s -o /dev/null -w "%{http_code}\n" https://localhost:5443/v2/; echo "curl exit $?"
000
curl exit 60
$ curl -s --cacert /home/learner/sbx/work/tls/ca.crt -o /dev/null -w "%{http_code}\n" https://localhost:5443/v2/
200
```

- **`-v /home/learner/sbx/work/tls:/certs:ro`** mounts the certificate directory read-only. **`REGISTRY_HTTP_ADDR`** moves the listener to 5443, and **`REGISTRY_HTTP_TLS_CERTIFICATE`** and **`_KEY`** turn on TLS with those files.
- **`curl -w "%{http_code}\n"`** prints only the HTTP status. The first try got none (`000`): curl's exit code 60 means it couldn't verify the certificate against the CAs it knows. **`--cacert ca.crt`** trusts the lab's CA for that one request, and `/v2/` answers 200.

`sbx` is in the same position as the first `curl`:

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.0
error: push config blob: Post "https://localhost:5443/v2/lab/lint-tools/blobs/uploads/": tls: failed to verify certificate: x509: certificate signed by unknown authority
$ cp /work/tls/ca.crt /usr/local/share/ca-certificates/lab-ca.crt && update-ca-certificates 2>&1 | tail -n 2
Running hooks in /etc/ca-certificates/update.d...
done.
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.0
Pushed localhost:5443/lab/lint-tools:1.0.0
Attached provenance to localhost:5443/lab/lint-tools@sha256:f72f34d5f1be795c6e67dcf06fa0a7cb8997e04ef29b08d69307b35e15e0e98c
```

`sbx` has no `--cacert`; it uses the system's trust store. Adding the CA there, the way the `internal-ca` mixin does inside a sandbox, fixes it. The push printed two things: the tag it pushed, and a provenance attestation attached to the kit's digest, `f72f34…`.

### The v2 artifact

```console
$ curl -s --cacert /home/learner/sbx/work/tls/ca.crt https://localhost:5443/v2/lab/lint-tools/tags/list
{"name":"lab/lint-tools","tags":["1.0.0","sha256-f72f34d5f1be795c6e67dcf06fa0a7cb8997e04ef29b08d69307b35e15e0e98c"]}
$ curl -s --cacert /home/learner/sbx/work/tls/ca.crt -H Accept:application/vnd.oci.image.manifest.v1+json https://localhost:5443/v2/lab/lint-tools/manifests/1.0.0 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.sandbox.kit.v2",
  "config": {
    "mediaType": "application/vnd.docker.sandbox.kit.v2.spec+yaml",
    "digest": "sha256:4bc66813ad8f715f620b3605e55c9586b5fbf711ffca3d9b0d7b0dcfb0237123",
    "size": 1082
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:48e25601286f98d2d9a1ae3a4f453ae686da94e1c2a67ceaff6115dd7c0a4c71",
      "size": 189
    }
  ],
  "annotations": {
    "org.opencontainers.image.created": "2026-09-29T05:39:43Z",
    "org.opencontainers.image.description": "A linter with the team's rules",
    "org.opencontainers.image.title": "Lint tools",
    "vnd.docker.sandbox.kit.kind": "mixin",
    "vnd.docker.sandbox.kit.name": "lint-tools",
    "vnd.docker.sandbox.kit.version": "1.0.0"
  }
}
$ curl -s --cacert /home/learner/sbx/work/tls/ca.crt -I -H Accept:application/vnd.oci.image.manifest.v1+json https://localhost:5443/v2/lab/lint-tools/manifests/1.0.0 | grep -i -E 'content-(type|length)|docker-content-digest'
content-type: application/vnd.oci.image.manifest.v1+json
docker-content-digest: sha256:f72f34d5f1be795c6e67dcf06fa0a7cb8997e04ef29b08d69307b35e15e0e98c
content-length: 778
```

The repository has two tags: `1.0.0`, and a `sha256-…` tag named after the kit's digest, read below. The manifest is an **OCI artifact**, not an image:

- **`artifactType: application/vnd.docker.sandbox.kit.v2`** says what it is. A v3 kit has no `artifactType`: it's an ordinary image.
- **`config`** isn't an image config. Its media type is `…kit.v2.spec+yaml`, and it is 1082 bytes, the size of `spec.yaml`.
- **One layer**, a gzipped tar of 189 bytes.
- **Six annotations**, taken from the spec: `description` and `title` (the `displayName`), the kit's `kind`, `name` and `version`, and `created`, the push time. "Standard OCI annotations (so distribution tooling can read kit metadata without pulling layers)" (from the help).
- **`-I`** asks for the headers only. `docker-content-digest` is the manifest's digest, `f72f34…`, the one the push printed, and `content-length` its size, 778 bytes.

The layer holds the static files, under the paths they land at:

```console
$ L=$(curl -s --cacert /home/learner/sbx/work/tls/ca.crt -H Accept:application/vnd.oci.image.manifest.v1+json https://localhost:5443/v2/lab/lint-tools/manifests/1.0.0 | jq -r '.layers[0].digest'); curl -s --cacert /home/learner/sbx/work/tls/ca.crt https://localhost:5443/v2/lab/lint-tools/blobs/$L | tar -tzvf -
-rw-r--r-- 1000/1000        17 1970-01-01 00:00 home/agent/.config/lint/rules.json
-rw-r--r-- 1000/1000         8 1970-01-01 00:00 workspace/.lintignore
$ L=$(curl -s --cacert /home/learner/sbx/work/tls/ca.crt -H Accept:application/vnd.oci.image.manifest.v1+json https://localhost:5443/v2/lab/lint-tools/manifests/1.0.0 | jq -r '.layers[0].digest'); curl -s --cacert /home/learner/sbx/work/tls/ca.crt https://localhost:5443/v2/lab/lint-tools/blobs/$L | tar -xzOf - spec.yaml | head -n 8
tar: spec.yaml: not found in archive
```

- `files/home/` became `home/agent/`, and `files/workspace/` became `workspace/`.
- Every entry is owned by `1000/1000` and dated `1970-01-01`: the times are zeroed, so the same files always give the same layer, `48e256…`.
- `spec.yaml` isn't in the layer. It's the config, as the next commands show.

The registry was then started fresh for the next captures, and the kit pushed to it again:

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.0
Pushed localhost:5443/lab/lint-tools:1.0.0
Attached provenance to localhost:5443/lab/lint-tools@sha256:c1dd47e2e08cb10eecaad7deae164713f54a344c773ae41f6e35a4647543dc11
```

Same directory, new digest: `c1dd47…`. The signing section explains why. From here on, `C`, `M`, `I` and `U` are shell variables that shorten the commands. These commands ran on the node, in `~/sbx/work/v2`, the directory the `sbx` container sees as `/work/v2`:

```bash
C='--cacert /home/learner/sbx/work/tls/ca.crt'
M='-H Accept:application/vnd.oci.image.manifest.v1+json'
I='-H Accept:application/vnd.oci.image.index.v1+json'
U=https://localhost:5443/v2/lab/lint-tools
```

The config blob is `spec.yaml`, byte for byte:

```console
$ sha256sum lint-tools/spec.yaml | cut -c1-64
4bc66813ad8f715f620b3605e55c9586b5fbf711ffca3d9b0d7b0dcfb0237123
$ curl -s $C $M $U/manifests/1.0.0 | jq -r .config.digest
sha256:4bc66813ad8f715f620b3605e55c9586b5fbf711ffca3d9b0d7b0dcfb0237123
$ curl -s $C $U/blobs/$(curl -s $C $M $U/manifests/1.0.0 | jq -r .config.digest) | head -n 6
schemaVersion: "2"
kind: mixin
name: lint-tools
displayName: Lint tools
version: "1.0.0"
description: A linter with the team's rules
```

The local file's SHA-256 is the config's digest, and the blob is the YAML itself, unparsed.

### Referrers, and the fallback tag

The provenance is an **OCI referrer**: a manifest whose `subject` points at the kit. A registry with the referrers API lists them at `/v2/<name>/referrers/<digest>`. `registry:3` doesn't have it:

```console
$ curl -s -o /dev/null -w "%{http_code}\n" $C $U/referrers/$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2)
404
$ curl -s $C $U/tags/list
{"name":"lab/lint-tools","tags":["1.0.0","sha256-c1dd47e2e08cb10eecaad7deae164713f54a344c773ae41f6e35a4647543dc11"]}
```

So `sbx` used the fallback from the OCI distribution spec, the **referrers tag schema**: it wrote an index under the tag `sha256-<digest of the kit>`, and adds each referrer to it. (`tr -d "\r"` removes the carriage return HTTP headers end with, and `cut -d" " -f2` keeps the value after the header name.)

```console
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:7aff684fc979bd17e734730ef8fa46fb0047af5ac2632314a15cbb0afb1ff4ed",
      "size": 1063,
      "annotations": {
        "org.opencontainers.image.created": "2026-09-29T05:40:41Z"
      },
      "artifactType": "application/vnd.docker.sandbox.kit.provenance.v1"
    }
  ]
}
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); P=$(curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -r ".manifests[0].digest"); curl -s $C $M $U/manifests/$P | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.sandbox.kit.provenance.v1",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.in-toto+json",
      "digest": "sha256:76af49db7bc9ae581bc5c20872398f6d1be8ec25b5536728c7f7ad6cdc2dbd7f",
      "size": 861
    }
  ],
  "subject": {
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "digest": "sha256:c1dd47e2e08cb10eecaad7deae164713f54a344c773ae41f6e35a4647543dc11",
    "size": 778,
    "annotations": {
      "org.opencontainers.image.created": "2026-09-29T05:40:41Z",
      "org.opencontainers.image.description": "A linter with the team's rules",
      "org.opencontainers.image.title": "Lint tools",
      "vnd.docker.sandbox.kit.kind": "mixin",
      "vnd.docker.sandbox.kit.name": "lint-tools",
      "vnd.docker.sandbox.kit.version": "1.0.0"
    },
    "artifactType": "application/vnd.docker.sandbox.kit.v2"
  },
  "annotations": {
    "org.opencontainers.image.created": "2026-09-29T05:40:41Z"
  }
}
```

- `${D#sha256:}` strips the `sha256:` prefix, so the tag is `sha256-c1dd47…`. The index lists one manifest, with `artifactType …kit.provenance.v1`.
- The provenance manifest has the **empty config**: `application/vnd.oci.empty.v1+json`, 2 bytes, inlined in `data` as base64. `e30=` is `{}`.
- Its layer is an **in-toto statement**, 861 bytes of JSON.
- **`subject`** is the kit: its digest, `c1dd47…`, and a copy of its annotations. This field is what makes it a referrer.

With the fallback, the list lives in a tag that any client with push access can rewrite. A registry with the referrers API, such as Docker Hub, builds the list itself from the `subject` fields.

### The provenance

```console
$ sbx kit provenance --help | sed -n 1,20p
EXPERIMENTAL: this command may change or be removed in future releases.

Print the SLSA provenance attestation attached to an OCI kit.

Provenance is attached by `sbx kit push` as an OCI referrer of the kit
manifest. It records the kit's content digests, the sandbox image its spec
declares, and the source git commit the kit was pushed from.

Provenance pushed without --sign is unsigned: it is printed but marked
UNSIGNED, because anyone with push access to the repository could have
written it. To verify a signed attestation, pass --key for a key-based
signature, or --certificate-identity (or --certificate-identity-regexp)
together with --certificate-oidc-issuer (or its regexp form) for a keyless
one; only attestations that verify and whose subject matches the kit's own
digest are reported as VERIFIED.

Usage:
  sbx kit provenance REFERENCE [flags]

Examples:
$ sbx kit provenance localhost:5443/lab/lint-tools:1.0.0
{
  "_type": "https://in-toto.io/Statement/v1",
  "subject": [
    {
      "name": "localhost:5443/lab/lint-tools",
      "digest": {
        "sha256": "f72f34d5f1be795c6e67dcf06fa0a7cb8997e04ef29b08d69307b35e15e0e98c"
      }
    }
  ],
  "predicateType": "https://slsa.dev/provenance/v1",
  "predicate": {
    "buildDefinition": {
      "buildType": "https://docker.com/sandbox/kit-push/v1",
      "externalParameters": {
        "reference": "localhost:5443/lab/lint-tools:1.0.0",
        "schemaVersion": "2"
      },
      "internalParameters": {
        "sbxVersion": "v0.46.0"
      },
      "resolvedDependencies": [
        {
          "name": "spec.yaml",
          "digest": {
            "sha256": "4bc66813ad8f715f620b3605e55c9586b5fbf711ffca3d9b0d7b0dcfb0237123"
          }
        },
        {
          "name": "files",
          "digest": {
            "sha256": "48e25601286f98d2d9a1ae3a4f453ae686da94e1c2a67ceaff6115dd7c0a4c71"
          }
        }
      ]
    },
    "runDetails": {
      "builder": {
        "id": "https://github.com/docker/sandboxes/sbx@v0.46.0"
      },
      "metadata": {
        "startedOn": "2026-09-29T05:39:43Z",
        "finishedOn": "2026-09-29T05:39:43Z"
      }
    }
  }
}
UNSIGNED provenance (no authorship claim):
```

This is the first push, `f72f34…`:

- **`_type`** and **`predicateType`**: an in-toto statement whose predicate is SLSA provenance v1, the format BuildKit writes for v3 kits too. The fields differ.
- **`subject`**: the kit's repository and manifest digest.
- **`buildType`**: `https://docker.com/sandbox/kit-push/v1`. Nothing was built; this records a push.
- **`externalParameters`**: what the user asked for, the reference and the schema version. **`internalParameters`**: the `sbx` version.
- **`resolvedDependencies`**: `spec.yaml` with the config's digest, `4bc668…`, and `files` with the layer's, `48e256…`. The kit's two parts, pinned. The push help says provenance also records "the declared sandbox image, and the source git commit when the directory is a working tree". `lint-tools` is a mixin with no image, and `/work/v2` isn't a Git working tree, so neither appears.
- **`builder.id`**: the `sbx` release. **`startedOn`** and **`finishedOn`**: the push time.
- **`UNSIGNED provenance (no authorship claim)`** is printed after the JSON. Anyone who can push to the repository could have written this; only a signature ties it to someone.

`sbx kit provenance` reads only these `sbx` referrers. The BuildKit attestation inside a v3 kit's index isn't one, which is why the last lesson got nothing from it.

### Pull, inspect and the allowlist

```console
$ sbx kit pull --help
EXPERIMENTAL: this command may change or be removed in future releases.

Pull a kit artifact from an OCI registry and save its layer payload to a file.

The reference should be in the format "registry/repo:tag" or
"registry/repo@sha256:digest" (e.g., "ghcr.io/myorg/my-plugin:1.0").

The file extension is chosen automatically based on the kit's format:
  schemaVersion: "1"  → <name>.zip      (legacy ZIP archive)
  schemaVersion: "2"  → <name>.tar.gz   (standard OCI tar+gzip layer)

The registry must support HTTPS.

Authentication: sbx registry secrets (sbx secret set --registry) take priority, falling back to the Docker credential store.

Usage:
  sbx kit pull REFERENCE [flags]

Flags:
  -h, --help            help for pull
  -o, --output string   Output file path (default: derived from reference + format)

Global Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging
```

"Save its layer payload" is exact. Remote sources must also be in `kit.allowedSources`, from the last lesson, and `pull` checks it:

```console
$ sbx kit pull localhost:5443/lab/lint-tools:1.0.0 -o lt.tgz
error: kit "localhost:5443/lab/lint-tools:1.0.0" cannot be installed — its source is not in your allowlist; current kit.allowedSources: docker.io/; allow this kit's publisher and re-run your original command; allowing any remote source is not recommended
  try: sbx settings set kit.allowedSources '["docker.io/","localhost:5443/lab/"]'
   or: sbx settings set kit.allowedSources '["*"]'
```

The error even suggests the exact setting. `push` and `sign` don't check the list: they only publish. With the lab's registry allowed:

```console
$ sbx settings set kit.allowedSources "[\"docker.io/\",\"localhost:5443/lab/\"]"
Setting "kit.allowedSources" updated: value=["docker.io/","localhost:5443/lab/"] source=override
$ mkdir -p pulled && cd pulled && sbx kit pull localhost:5443/lab/lint-tools:1.0.0 && ls -l
Pulled localhost:5443/lab/lint-tools:1.0.0 to lint-tools-1.0.0.tar.gz
total 4
-rw-r--r-- 1 root root 189 Sep 29 05:39 lint-tools-1.0.0.tar.gz
$ cd pulled && tar -tzvf lint-tools*.tar.gz
-rw-r--r-- 1000/1000        17 1970-01-01 00:00 home/agent/.config/lint/rules.json
-rw-r--r-- 1000/1000         8 1970-01-01 00:00 workspace/.lintignore
$ cd pulled && sbx kit validate ./lint-tools*.tar.gz; mkdir -p x && tar -xzf lint-tools*.tar.gz -C x && sbx kit validate ./x
error: artifact zip "./lint-tools-1.0.0.tar.gz": zip: not a valid zip file; artifact validation failed
error: artifact: spec.yaml (or spec.yml) is required: open x/spec.yml: no such file or directory; artifact validation failed
  try: sbx kit validate --help
```

The file is named after the reference, repository and tag, and it is 189 bytes: the layer and nothing else. It isn't a kit. `validate` reads a file as a ZIP and fails; unpacked, it has no `spec.yaml`. The docs describe `pull` as downloading "a kit from a registry as a ZIP file", which is the v1 behavior. For a v2 kit, the spec is the config blob, so to rebuild the directory you fetch that blob as `spec.yaml` and move `home/agent/` to `files/home/` and `workspace/` to `files/workspace/`. To use a published kit, you don't need any of that: pass the reference.

`inspect` reads an OCI reference directly. `validate` doesn't:

```console
$ sbx kit inspect localhost:5443/lab/lint-tools:1.0.0 | head -n 8

  Name:           lint-tools
  Kind:           mixin
  Schema:         v2
  Display:        Lint tools
  Description:    A linter with the team's rules

  Arguments:
$ sbx kit inspect localhost:5443/lab/lint-tools:1.0.0 --kit-arg mode=fix --json | grep LINT_MODE
      "LINT_MODE": "fix"
$ sbx kit validate localhost:5443/lab/lint-tools:1.0.0
error: OCI references are not supported for validation; use a local directory or ZIP file
  try: sbx kit validate --help
```

Validate before you push, from the directory. After that, `inspect` is the check.

For registries other than the lab's: "For Docker Hub, `sbx kit pull` and `sbx kit push` use the session from `sbx login`. For other registries, they prefer credentials stored with `sbx secret set --registry`. Both commands fall back to the Docker credential store, so credentials from `docker login` also work." (from the docs)

### The v1 artifact, for contrast

`v1net` is a v1 mixin, used again in the migration section. Pushed:

```console
$ sbx kit push ./v1net localhost:5443/lab/v1net:1.0.0
Pushed localhost:5443/lab/v1net:1.0.0
Attached provenance to localhost:5443/lab/v1net@sha256:35c3ff52668e14eb600ab75f413ac6b7e1d732733728410ea565f22e64433794
$ curl -s --cacert /home/learner/sbx/work/tls/ca.crt -H Accept:application/vnd.oci.image.manifest.v1+json https://localhost:5443/v2/lab/v1net/manifests/1.0.0 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.sandbox.kit.v1",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.docker.sandbox.kit.v1.content.zip",
      "digest": "sha256:e054eb8ba793e16eac4a44f767aa097890623ab87d96ebff5f1545bdbb3ed4fd",
      "size": 241
    }
  ],
  "annotations": {
    "org.opencontainers.image.created": "2026-09-29T05:39:49Z",
    "vnd.docker.sandbox.kit.kind": "mixin",
    "vnd.docker.sandbox.kit.name": "v1net"
  }
}
$ cd pulled && sbx kit pull localhost:5443/lab/v1net:1.0.0 && ls -l && unzip -l v1net*.zip 2>&1 | tail -n 4
Pulled localhost:5443/lab/v1net:1.0.0 to v1net-1.0.0.zip
total 12
-rw-r--r-- 1 root root  189 Sep 29 05:39 lint-tools-1.0.0.tar.gz
-rw-r--r-- 1 root root  241 Sep 29 05:39 v1net-1.0.0.zip
drwxrwxrwx 4 root root 4096 Sep 29 05:39 x
---------  ---------- -----   ----
       84  2026-09-29 05:38   spec.yaml
---------                     -------
       84                     1 file
```

A v1 kit is one ZIP layer holding the whole directory, `spec.yaml` included, with the empty config and only `kind` and `name` as annotations. So a pulled v1 kit is a usable ZIP, and a pulled v2 kit isn't. The `v1net` spec had no `version`, so the file is still named `v1net-1.0.0.zip`: the name came from the reference's tag.

The three formats side by side:

| | v1 | v2 | v3 |
|---|---|---|---|
| `artifactType` | `…sandbox.kit.v1` | `…sandbox.kit.v2` | None: an image |
| Config | Empty (`{}`) | `spec.yaml` | An image config |
| Layers | One ZIP of the directory | One tar+gzip of `files/` | The recipe's layers, plus staged sources |
| Metadata | 2 annotations | 6 annotations | The descriptor and three more in annotations |
| Built by | `sbx kit push` | `sbx kit push` | Buildx |

```quiz
id: v2-pull
question: "You run `sbx kit pull` on a v2 kit and get `my-kit-1.0.0.tar.gz`. `sbx kit validate` on it fails. What's in the file?"
options:
  - text: "Only the layer: the kit's static files under `home/agent/` and `workspace/`. The spec is the manifest's config blob"
    correct: true
  - text: "A corrupted ZIP: the download was interrupted"
    why: "It's a valid gzipped tar. `validate` fails because it reads a file as a ZIP, and because there's no spec in it."
  - text: "The whole kit directory, but it must be renamed to `.zip`"
    why: "That's the v1 format. A v2 layer holds only the files."
  - text: "The provenance attestation"
    why: "The provenance is a separate referrer. `pull` saves the kit's layer."
explain: "v2 splits the kit: `spec.yaml` becomes the config, `files/` the one layer. `pull` saves the layer payload. To use the kit, pass the reference itself to `sbx`."
```

## Sign and verify

"Use cosign-compatible Sigstore signatures to verify who approved a kit and that its signed content hasn't changed. Signing is keyless by default. Verify a keyless signature with the certificate identity and OpenID Connect (OIDC) issuer" (from the docs):

```console
$ sbx kit sign ./my-kit/
$ sbx kit verify \
    --certificate-identity user@example.com \
    --certificate-oidc-issuer https://accounts.google.com \
    ./my-kit/
```

```console
$ sbx kit sign --help
EXPERIMENTAL: this command may change or be removed in future releases.

Sign a kit artifact with cosign-compatible Sigstore signatures.

For a local directory, a detached signature bundle is written to
kit.sig.bundle next to spec.yaml. For an OCI reference, the
signature is attached to the kit manifest as an OCI referrer.

Signing is keyless by default (Fulcio + Rekor), which requires an OIDC
identity token. In CI the token is minted automatically by the detected
platform (GitHub Actions, Buildkite, GCP, SPIFFE, or a projected
service-account token on disk). Elsewhere, supply one with
--identity-token-file or --identity-token, or complete an interactive
browser login. Prefer the file form: process arguments are readable by
other local users and are recorded in shell history. A token is never
read from SIGSTORE_ID_TOKEN, so it cannot be chosen by anything that can
set an environment variable. Use --key for key-based signing with an
unencrypted PEM private key.

For private kits whose signing event must not leak to a public log, pass
--tlog-upload=false to skip the Rekor transparency log. This only affects
keyless signing (key-based signing never uploads to Rekor) and requires
the signing config to provide a timestamp authority so the signature stays
verifiable after the short-lived certificate expires. For fully offline,
private signing, prefer key-based signing with --key.

Usage:
  sbx kit sign REFERENCE [flags]

Examples:
  # Keyless-sign a local kit directory
  sbx kit sign ./my-kit/

  # Key-based sign an OCI kit
  sbx kit sign --key cosign.key ghcr.io/org/my-kit:1.0

  # Keyless-sign without uploading to the public transparency log
  sbx kit sign --tlog-upload=false ghcr.io/org/private-kit:1.0

Flags:
  -h, --help                         help for sign
      --identity-token string        OIDC identity token for keyless signing; defaults to the ambient CI provider, then an interactive browser login
      --identity-token-file string   File holding the OIDC identity token; keeps it out of the process arguments
      --key string                   Private key for key-based signing (PEM); omit for keyless signing
      --tlog-upload                  Upload the keyless signature to the Rekor transparency log; set false for private kits (default true)

Global Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging
```

The two ways to sign:

- **Keyless** (the default). **Fulcio**, Sigstore's certificate authority, issues a certificate valid for minutes to whoever proves an identity with an OIDC token, such as a Google account or a CI job. **Rekor** is the public log that records the signing, so the signature still verifies after the certificate expires. The identity is what you trust: an email and its issuer. In CI the token comes from the platform; on a laptop, a browser login. `--tlog-upload=false` keeps a private kit's signing out of the public log, but then it needs a timestamp authority instead.
- **With a key**: "an ECDSA P-256 key pair" (from the docs). Nothing leaves your machine, and "key-based signing never uploads to Rekor" (from the help). The key is what you trust, so you have to guard it and hand out the public half.

The lab has no identity provider, so it signs with a key. `openssl` makes the pair:

```console
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out cosign.key 2>/dev/null && openssl pkey -in cosign.key -pubout -out cosign.pub && head -n 1 cosign.key cosign.pub
==> cosign.key <==
-----BEGIN PRIVATE KEY-----

==> cosign.pub <==
-----BEGIN PUBLIC KEY-----
```

`genpkey` writes a P-256 private key in PEM, unencrypted, as `sign` requires. `pkey -pubout` writes its public half. (`sign` wants "an unencrypted PEM private key", from the help. `cosign generate-key-pair` writes an encrypted one.) `head -n 1` prints each file's first line under a `==>` header, the PEM type.

### Sign a directory

```console
$ sbx kit sign --key cosign.key ./lint-tools
Signed ./lint-tools (directory)
$ ls -la lint-tools; head -c 300 lint-tools/kit.sig.bundle; echo
total 20
drwxrwxrwx  3 root root 4096 Sep 29 05:55 .
drwxrwxrwx 14 root root 4096 Sep 29 05:42 ..
drwxrwxrwx  4 root root 4096 Sep 29 05:38 files
-rw-r--r--  1 root root  387 Sep 29 05:55 kit.sig.bundle
-rw-rw-rw-  1 root root 1082 Sep 29 05:39 spec.yaml
{"mediaType":"application/vnd.dev.sigstore.bundle.v0.3+json", "verificationMaterial":{"publicKey":{"hint":"nIvH05NQeHg/hQ6X0GTnmtSw9VJLqXUuOCFXvVDRT20="}}, "messageSignature":{"messageDigest":{"algorithm":"SHA2_256", "digest":"mwac5YfyoxFYp3GNiOfPgO9qhv0PmSoLUs8ad1b580w="}, "signature":"MEYCIQC7fj5Y
```

`sign` wrote `kit.sig.bundle`, 387 bytes, next to `spec.yaml`. It is a **Sigstore bundle**:

- **`mediaType`**: bundle format v0.3.
- **`verificationMaterial.publicKey.hint`**: which key signed it. A keyless bundle has the signer's certificate here instead.
- **`messageSignature.messageDigest`**: the SHA-256 of what was signed, in base64: a digest of the kit's content.
- **`signature`**: the ECDSA signature over it, in base64 (cut off by `head -c 300`).

"For a local directory, `sbx kit sign` writes a `kit.sig.bundle` file next to `spec.yaml`. Commit this file so consumers can verify a kit loaded from the Git repository." (from the docs)

```console
$ sbx kit verify --key cosign.pub ./lint-tools
VERIFIED: ./lint-tools (directory)
$ sbx kit verify --key cosign.pub ./lint-tools --json
{
  "reference": "./lint-tools",
  "kind": "directory",
  "verified": true
}
```

Now break it. One static file changes, then changes back:

```console
$ echo "{\"strict\": false}" > lint-tools/files/home/.config/lint/rules.json && sbx kit verify --key cosign.pub ./lint-tools
error: kit signature verification failed: failed to verify signature: could not verify message: invalid signature when validating ASN.1 encoded signature
$ echo "{\"strict\": true}" > lint-tools/files/home/.config/lint/rules.json && sbx kit verify --key cosign.pub ./lint-tools
VERIFIED: ./lint-tools (directory)
```

The signature covers `files/` as well as the spec: changing one word in `rules.json` failed it, and restoring the exact bytes passed it again. "ASN.1 encoded signature" is the format of an ECDSA signature; the message means the digest of the current content isn't the one that was signed. A different key fails the same way:

```console
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out other.key 2>/dev/null && openssl pkey -in other.key -pubout -out other.pub && sbx kit verify --key other.pub ./lint-tools
error: kit signature verification failed: failed to verify signature: could not verify message: invalid signature when validating ASN.1 encoded signature
```

And a ZIP can't be signed at all:

```console
$ sbx kit sign --key cosign.key ./lint-tools.zip
error: unsupported reference kind for kit signatures: signing requires a local directory or an OCI reference; got zip reference "./lint-tools.zip"
```

### Sign an OCI kit

"For an OCI kit, the signature is stored as an OCI referrer. You can sign an OCI kit after pushing it, or push and sign it in one step" (from the docs). After pushing:

```console
$ sbx kit verify --key cosign.pub localhost:5443/lab/lint-tools:1.0.0
error: kit is not signed
$ sbx kit sign --key cosign.key localhost:5443/lab/lint-tools:1.0.0
Signed localhost:5443/lab/lint-tools:1.0.0 (oci)
$ sbx kit verify --key cosign.pub localhost:5443/lab/lint-tools:1.0.0
VERIFIED: localhost:5443/lab/lint-tools:1.0.0 (oci)
$ sbx kit verify --key cosign.pub localhost:5443/lab/lint-tools:1.0.0 --json
{
  "reference": "localhost:5443/lab/lint-tools:1.0.0",
  "kind": "oci",
  "verified": true
}
```

An unsigned kit gets its own message, `kit is not signed`, not a verification failure. In the second registry, where `1.0.0` was `c1dd47…`, the same `sign` added a second referrer to the fallback index:

```console
$ sbx kit sign --key cosign.key localhost:5443/lab/lint-tools:1.0.0
Signed localhost:5443/lab/lint-tools:1.0.0 (oci)
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -c ".manifests[] | {artifactType, digest: .digest[7:19], size}"
{"artifactType":"application/vnd.docker.sandbox.kit.provenance.v1","digest":"7aff684fc979","size":1063}
{"artifactType":"application/vnd.docker.sandbox.kit.signature.v1","digest":"03167c3b98a5","size":710}
```

The provenance from the push, and the signature, `…kit.signature.v1`. Signing added a referrer; the kit's own manifest didn't change. Push and sign in one step, here to a third fresh registry:

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.0 --sign --key cosign.key
Pushed localhost:5443/lab/lint-tools:1.0.0
Signed localhost:5443/lab/lint-tools@sha256:59aa17ec57e3e0d348ac826cdb85aa4944c0f203724810bb344e82eb24aee36e
Attached signed provenance to localhost:5443/lab/lint-tools@sha256:59aa17ec57e3e0d348ac826cdb85aa4944c0f203724810bb344e82eb24aee36e
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); S=$(curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -r ".manifests[] | select(.artifactType | endswith(\"signature.v1\")) | .digest"); curl -s $C $M $U/manifests/$S | jq "del(.subject.annotations)"
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.sandbox.kit.signature.v1",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.dev.sigstore.bundle.v0.3+json",
      "digest": "sha256:7e97f477ee13e163992b69ac966a254ca3ee7b37001cea3a3c9815d36b8477d0",
      "size": 387
    }
  ],
  "subject": {
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "digest": "sha256:59aa17ec57e3e0d348ac826cdb85aa4944c0f203724810bb344e82eb24aee36e",
    "size": 778
  },
  "annotations": {
    "org.opencontainers.image.created": "2026-09-29T05:41:08Z"
  }
}
```

The push printed three steps: the push, the signature on digest `59aa17…`, and a signed provenance. The signature manifest has the empty config, a `subject` pointing at the kit, and one layer: a Sigstore bundle of 387 bytes, the same format as the directory's `kit.sig.bundle`. (`del(.subject.annotations)` hides the kit's annotations, which the subject repeats.) What it signed:

```console
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); S=$(curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -r ".manifests[] | select(.artifactType | endswith(\"signature.v1\")) | .digest"); B=$(curl -s $C $M $U/manifests/$S | jq -r ".layers[0].digest"); curl -s $C $U/blobs/$B | jq "{mediaType, verificationMaterial, messageSignature: {messageDigest: .messageSignature.messageDigest.algorithm, signature: (.messageSignature.signature[0:12] + \"…\")}}"
{
  "mediaType": "application/vnd.dev.sigstore.bundle.v0.3+json",
  "verificationMaterial": {
    "publicKey": {
      "hint": "nIvH05NQeHg/hQ6X0GTnmtSw9VJLqXUuOCFXvVDRT20="
    }
  },
  "messageSignature": {
    "messageDigest": "SHA2_256",
    "signature": "MEUCIQDKFAmC…"
  }
}
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); echo $D; S=$(curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -r ".manifests[] | select(.artifactType | endswith(\"signature.v1\")) | .digest"); B=$(curl -s $C $M $U/manifests/$S | jq -r ".layers[0].digest"); curl -s $C $U/blobs/$B | jq -r ".messageSignature.messageDigest.digest" | base64 -d | od -An -tx1 | tr -d " \n"; echo
sha256:59aa17ec57e3e0d348ac826cdb85aa4944c0f203724810bb344e82eb24aee36e
59aa17ec57e3e0d348ac826cdb85aa4944c0f203724810bb344e82eb24aee36e
$ openssl pkey -pubin -in /home/learner/sbx/work/v2/cosign.pub -outform DER | openssl dgst -sha256 -binary | base64
nIvH05NQeHg/hQ6X0GTnmtSw9VJLqXUuOCFXvVDRT20=
```

- The bundle's **message digest**, decoded from base64 to hex (`base64 -d | od -An -tx1`, with the spaces and newlines removed), is `59aa17…`: the **kit's manifest digest**. That manifest names the config (`spec.yaml`) and the layer (`files/`) by digest, so signing it covers both.
- The **hint** is the SHA-256 of the public key in DER form, in base64. The last command recomputes it from `cosign.pub` and gets the same string, the hint the directory's `kit.sig.bundle` carried too: one key. Verification uses it to pick the key; it's not a secret.

### A signature follows a digest, not a tag

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.1 --sign --key cosign.key
Pushed localhost:5443/lab/lint-tools:1.0.1
Signed localhost:5443/lab/lint-tools@sha256:63b04f4ef18c746ca8646801b96c3e04fd07f86ddbf259a0a4ec32b83b45c17e
Attached signed provenance to localhost:5443/lab/lint-tools@sha256:63b04f4ef18c746ca8646801b96c3e04fd07f86ddbf259a0a4ec32b83b45c17e
$ sbx kit verify --key cosign.pub localhost:5443/lab/lint-tools:1.0.1
VERIFIED: localhost:5443/lab/lint-tools:1.0.1 (oci)
$ sed -i "s/description: Rule set version/description: Rules/" lint-tools/spec.yaml && sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.1 && sbx kit verify --key cosign.pub localhost:5443/lab/lint-tools:1.0.1
Pushed localhost:5443/lab/lint-tools:1.0.1
Attached provenance to localhost:5443/lab/lint-tools@sha256:01f5f80a5648939d7543af52704db83e592481255ba2a66ca43892977839a2a0
error: kit is not signed
```

`sed -i` edited one argument description in place, and the unsigned push moved the tag `1.0.1` to a new digest, `01f5f8…`. The signature still exists, as a referrer of `63b04f…`, and nobody looks there: `verify` resolves the tag to its current digest, which has none.

Changed content gets a new digest, so that much is expected. Identical content gets one too. In the second registry, `1.0.0` was `c1dd47…`, signed above. The same directory, pushed again a second later:

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.0
Pushed localhost:5443/lab/lint-tools:1.0.0
Attached provenance to localhost:5443/lab/lint-tools@sha256:01a493598f2e9e9ddd69257b1472efb492b09427bfb83be65cb545f957d9206d
$ curl -s $C $M $U/manifests/1.0.0 | jq -c "[.config.digest[7:19], .layers[0].digest[7:19], .annotations[\"org.opencontainers.image.created\"], .annotations[\"vnd.docker.sandbox.kit.version\"]]"
["4bc66813ad8f","48e25601286f","2026-09-29T05:40:42Z","1.0.0"]
$ sbx kit verify --key cosign.pub localhost:5443/lab/lint-tools:1.0.0
error: kit is not signed
```

`c1dd47…` became `01a493…`. `jq`'s `[7:19]` slices twelve characters after `sha256:`: the config and the layer are the same blobs as before. Only `created` moved, from `05:40:41` (in the provenance's `subject` above) to `05:40:42`. The annotation has one-second resolution, so a push of identical content in the same second gets the same digest, and any later push gets a new one. The new digest has no signature, and `verify` says so.

The version annotation comes from the spec, not the tag. The same directory was also pushed as `2.0.0`:

```console
$ curl -s $C $M $U/manifests/2.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.version\"]"
1.0.0
```

It still says `1.0.0`. Bump `version:` in the spec when you release, or the tag and the kit disagree.

So sign on every push (`--sign`), and hand out references with a digest when they must stay pinned to what was signed.

"The signature covers `spec.yaml` and the kit's `files/` content, but not mutable dependencies such as image tags or content downloaded by install and startup commands. Pin those dependencies by digest or checksum when they must remain immutable." (from the docs) `lint-tools` installs `shellcheck` with `apt-get`: whatever version the mirror serves that day. The signature proves the command; it says nothing about the package.

### Signed provenance

"The provenance is unsigned unless --sign is given, in which case it is signed as a DSSE in-toto attestation with the same identity or key." (from the help) In a fresh registry, one `--sign` push, its fallback index, and the signed provenance taken apart:

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.0 --sign --key cosign.key
Pushed localhost:5443/lab/lint-tools:1.0.0
Signed localhost:5443/lab/lint-tools@sha256:4c30dca0e453df022d26a2ed58114f6cf8e5b4a78f7345072398cf338e6b6577
Attached signed provenance to localhost:5443/lab/lint-tools@sha256:4c30dca0e453df022d26a2ed58114f6cf8e5b4a78f7345072398cf338e6b6577
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -c ".manifests[] | {artifactType, size}"
{"artifactType":"application/vnd.docker.sandbox.kit.signature.v1","size":710}
{"artifactType":"application/vnd.docker.sandbox.kit.provenance.v1","size":1081}
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); P=$(curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -r ".manifests[] | select(.artifactType | endswith(\"provenance.v1\")) | .digest"); B=$(curl -s $C $M $U/manifests/$P | jq -r ".layers[0].digest"); curl -s $C $M $U/manifests/$P | jq -c "[.layers[].mediaType]"; curl -s $C $U/blobs/$B | jq -c keys; curl -s $C $U/blobs/$B | jq "{verificationMaterial, dsseEnvelope: {payloadType: .dsseEnvelope.payloadType, signatures: [.dsseEnvelope.signatures[] | keys]}}"
["application/vnd.dev.sigstore.bundle.v0.3+json"]
["dsseEnvelope","mediaType","verificationMaterial"]
{
  "verificationMaterial": {
    "publicKey": {
      "hint": "nIvH05NQeHg/hQ6X0GTnmtSw9VJLqXUuOCFXvVDRT20="
    }
  },
  "dsseEnvelope": {
    "payloadType": "application/vnd.in-toto+json",
    "signatures": [
      [
        "sig"
      ]
    ]
  }
}
$ D=$(curl -s $C -I $M $U/manifests/1.0.0 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); P=$(curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -r ".manifests[] | select(.artifactType | endswith(\"provenance.v1\")) | .digest"); B=$(curl -s $C $M $U/manifests/$P | jq -r ".layers[0].digest"); curl -s $C $U/blobs/$B | jq -r ".dsseEnvelope.payload" | base64 -d | jq -c "{_type, predicateType, subject: .subject[0].digest.sha256[0:12]}"; echo $D
{"_type":"https://in-toto.io/Statement/v1","predicateType":"https://slsa.dev/provenance/v1","subject":"4c30dca0e453"}
sha256:4c30dca0e453df022d26a2ed58114f6cf8e5b4a78f7345072398cf338e6b6577
```

- **Two referrers**, the signature and the provenance. With `--sign` there is no unsigned provenance, and the provenance is 1081 bytes instead of 1063.
- **Its layer is a Sigstore bundle**, like the signature's. `jq -c keys` lists the bundle's top-level fields: a `dsseEnvelope` where the signature's bundle has `messageSignature`.
- **A DSSE envelope** (Dead Simple Signing Envelope) signs a payload together with its type. `payloadType` is `application/vnd.in-toto+json`, and the one entry in `signatures` holds a `sig`. `verificationMaterial` has the same key hint as the signatures, `nIvH05…`.
- **`payload`** is the statement, base64-encoded. Decoded (`base64 -d`), it's an in-toto statement with the SLSA provenance predicate, like the unsigned one, and its subject is the kit's digest, `4c30dc…`, the one `echo $D` printed.

`sbx kit provenance` verifies it with a key or a keyless identity. The rest of its help:

```console
$ sbx kit provenance --help | sed -n 20,60p
Examples:
  # Show provenance (unsigned attestations are printed as-is)
  sbx kit provenance ghcr.io/org/my-kit:1.0

  # Verify a signed attestation before printing it
  sbx kit provenance \
    --certificate-identity user@example.com \
    --certificate-oidc-issuer https://accounts.google.com \
    ghcr.io/org/my-kit:1.0

Flags:
      --certificate-identity string             Exact keyless signer identity (certificate SAN)
      --certificate-identity-regexp string      Keyless signer identity regexp (certificate SAN)
      --certificate-oidc-issuer string          Exact keyless OIDC issuer
      --certificate-oidc-issuer-regexp string   Keyless OIDC issuer regexp
  -h, --help                                    help for provenance
      --insecure-ignore-tlog                    Do not require a Rekor transparency-log entry (for private keyless signatures)
      --json                                    Output in JSON format
      --key string                              Public key for key-based verification (PEM)

Global Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging
```

In the second registry, right after the `2.0.0` push, the same directory went out as `1.0.2` with `--sign`:

```console
$ sbx kit push ./lint-tools localhost:5443/lab/lint-tools:1.0.2 --sign --key cosign.key
Pushed localhost:5443/lab/lint-tools:1.0.2
Signed localhost:5443/lab/lint-tools@sha256:e6137d06f5128cbb3c08d322e196723b78859f31567c7c9ef69ef4e7e895d57d
Attached signed provenance to localhost:5443/lab/lint-tools@sha256:e6137d06f5128cbb3c08d322e196723b78859f31567c7c9ef69ef4e7e895d57d
$ sbx kit provenance --key cosign.pub localhost:5443/lab/lint-tools:1.0.2 | tail -n 3
VERIFIED provenance:
    }
  }
}
$ sbx kit provenance localhost:5443/lab/lint-tools:1.0.2 | tail -n 2
UNSIGNED provenance (no authorship claim):
note: 1 signed attestation(s) not shown; pass --key, or --certificate-identity and --certificate-oidc-issuer, to verify and print them
  }
}
$ D=$(curl -s $C -I $M $U/manifests/1.0.2 | grep -i docker-content-digest | tr -d "\r" | cut -d" " -f2); curl -s $C $I $U/manifests/sha256-${D#sha256:} | jq -c ".manifests[] | {artifactType, digest: .digest[7:19], size}"
{"artifactType":"application/vnd.docker.sandbox.kit.provenance.v1","digest":"4b82c990c105","size":1063}
{"artifactType":"application/vnd.docker.sandbox.kit.signature.v1","digest":"c6898d80bbf4","size":710}
{"artifactType":"application/vnd.docker.sandbox.kit.provenance.v1","digest":"d15d55a93ebc","size":1081}
```

With `--key`, the signed attestation verified and printed under `VERIFIED provenance:`. Without it, `sbx` printed only unsigned provenance and a note that one signed attestation wasn't shown.

This kit had an unsigned provenance too, and the index explains why. `1.0.2`'s digest, `e6137d…`, was also `2.0.0`'s: the unsigned `2.0.0` push of the same directory landed in the same second, so it made the same manifest and attached its unsigned provenance (1063 bytes). The `--sign` push then added the signature and the signed provenance (1081 bytes) to the same digest. Referrers accumulate per digest; nothing removes the old ones.

```quiz
id: v2-sign-tag
question: "You pushed `team/lint:1.0.0` with `--sign`, fixed a typo, and pushed `team/lint:1.0.0` again without it. `sbx kit verify --key cosign.pub team/lint:1.0.0` says `kit is not signed`. Where did the signature go?"
options:
  - text: "Nowhere: it's still a referrer of the old digest. The tag now points at a new, unsigned manifest"
    correct: true
  - text: "The second push deleted it"
    why: "Pushing never removes referrers. The old manifest and its signature stay in the repository."
  - text: "The typo fix changed the key"
    why: "The key didn't change. The content did, so the digest did."
  - text: "It's in `kit.sig.bundle` in the directory"
    why: "`kit.sig.bundle` is for signing a directory. An OCI signature is a referrer of the manifest digest."
explain: "A signature signs one manifest digest. Every push makes a new digest, even for identical content a second later. Sign every push, and pin by digest when it matters."
```

## Require signed kits

"Set `kit.trustedSigners` to the identities or keys you trust before requiring signatures. Otherwise, `sbx` uses the default policy, which trusts Docker employee identities attested by Google's OpenID Connect issuer. A keyless policy must specify both the certificate identity and its OpenID Connect issuer" (from the docs):

```console
$ sbx settings set kit.trustedSigners \
    '[{"identity":"release-bot@example.com","issuer":"https://accounts.google.com"}]'
$ sbx settings set kit.requireSignature true
```

"To trust a key-based signature, set the policy to the public key path" (from the docs). The lab trusts its key:

```console
$ sbx settings set kit.trustedSigners "[{\"key\":\"/work/v2/cosign.pub\"}]" && sbx settings set kit.requireSignature true && sbx settings get kit.requireSignature
Setting "kit.trustedSigners" updated: value=[{"key":"/work/v2/cosign.pub"}] source=override
Setting "kit.requireSignature" updated: value=true source=override
true
```

"When `kit.requireSignature` is `true`, `sbx` rejects unsigned kits, signatures that don't match `kit.trustedSigners`, and ZIP kits. This policy applies when a kit is loaded from a local directory, Git repository, or OCI registry." (from the docs) Every kind, tried:

```console
$ sbx kit inspect ./lint-tools | head -n 5

  Name:           lint-tools
  Kind:           mixin
  Schema:         v2
  Display:        Lint tools
✓ Verified kit signature: ./lint-tools (key)
$ sbx kit inspect ./mybox | head -n 5
error: kit "./mybox" cannot be installed — kit.requireSignature=true and no trusted signature was found: kit signature required by policy: ./mybox is not signed; sign it with a trusted signer and re-push, add the signer to the trusted signers, or disable the requirement
  try: sbx kit sign --help
   or: sbx settings set kit.trustedSigners <signers>
   or: sbx settings set kit.requireSignature false
$ sbx kit inspect ./lint-tools.zip | head -n 5
error: kit "./lint-tools.zip" cannot be installed — kit.requireSignature=true but this reference kind cannot be signature-verified; signature verification is supported for local directories, git repositories, and OCI references; use a signed OCI reference, or disable the requirement
  try: sbx kit verify --help
   or: sbx settings set kit.requireSignature false
$ sbx kit validate ./mybox
error: kit "./mybox" cannot be installed — kit.requireSignature=true and no trusted signature was found: kit signature required by policy: ./mybox is not signed; sign it with a trusted signer and re-push, add the signer to the trusted signers, or disable the requirement; artifact validation failed
  try: sbx kit sign --help
   or: sbx settings set kit.trustedSigners <signers>
   or: sbx settings set kit.requireSignature false
```

- **The signed directory** loaded, with a confirmation line saying which kind of signer matched: `(key)`. It printed after `head` had its five lines, because it went to stderr and `head` only cuts stdout.
- **The unsigned directory** was refused, by `inspect` and by `validate`: the policy runs whenever a kit is loaded, before any sandbox. The three `try` lines are the three ways out.
- **The ZIP** was refused for its kind, not its content: it can't carry a signature.

The same on OCI references:

```console
$ sbx kit inspect localhost:5443/lab/lint-tools:1.0.0 | tail -n 3
✓ Verified kit signature: localhost:5443/lab/lint-tools:1.0.0 (key)
    Environment:  1 variables, 1 proxy-managed
    Commands:     1 install, 1 startup, 1 init files
    Files:        1 home, 1 workspace
$ sbx kit inspect localhost:5443/lab/lint-tools:1.0.1 | head -n 6
error: kit "localhost:5443/lab/lint-tools:1.0.1" cannot be installed — kit.requireSignature=true and no trusted signature was found: kit signature required by policy: localhost:5443/lab/lint-tools:1.0.1 is not signed; sign it with a trusted signer and re-push, add the signer to the trusted signers, or disable the requirement
  try: sbx kit sign --help
   or: sbx settings set kit.trustedSigners <signers>
   or: sbx settings set kit.requireSignature false
```

`1.0.0` was signed at the time and loaded. `1.0.1` was the tag moved by the unsigned push, and was refused. Then the lab put the defaults back:

```console
$ sbx settings unset kit.requireSignature; sbx settings unset kit.trustedSigners; sbx settings get kit.requireSignature
Override for "kit.requireSignature" removed; setting now evaluates from env var or default.
Override for "kit.trustedSigners" removed; setting now evaluates from env var or default.
false
```

`unset` removes the override, so the value falls back to the environment variable or the default, as the configuration lesson showed.

"V3 source directories and Git sources don't support the source-signing workflow. Use a signed OCI image when signatures are required." (from the docs) For v2, a directory and a Git repository can be signed, with `kit.sig.bundle` committed. Only a ZIP can't.

```quiz
id: v2-policy
question: "`kit.requireSignature` is `true`, and `kit.trustedSigners` trusts your key. Which of these loads?"
options:
  - text: "A directory with a `kit.sig.bundle` made by your key, whose files haven't changed since"
    correct: true
  - text: "A ZIP packed from that signed directory"
    why: "ZIPs are refused by kind: they can't carry a verifiable signature."
  - text: "An OCI tag you signed, then pushed again without `--sign`"
    why: "The tag now names a new digest with no signature."
  - text: "Any kit, as long as `sbx kit validate` passes"
    why: "`validate` itself applies the policy and fails on unsigned kits."
explain: "The policy checks a trusted signature on directories, Git sources and OCI references, and refuses ZIPs outright."
```

## From v1, and on to v3

### v1 to v2

"Version `"1"` also remains accepted." (from the docs) A v1 kit validates, with a deprecation warning for each old field:

```yaml
schemaVersion: "1"
kind: mixin
name: v1net
network:
  allowedDomains: [example.com]
```

```console
$ sbx kit validate ./v1net --json
{
  "reference": "./v1net",
  "kind": "directory",
  "valid": true,
  "warnings": [
    "deprecated field \"network.allowedDomains\": use 'permissions.network.allow' instead (kit-spec v2)"
  ]
}
$ sbx kit inspect ./v1net

  Name:           v1net
  Kind:           mixin
  Schema:         v1

  Policies:
    Network:      1 allow, 0 deny

  Notices (1):
    - deprecated field "network.allowedDomains": use 'permissions.network.allow' instead (kit-spec v2)
```

The same block under `schemaVersion: "2"` was the decode error `bad1` got. "When migrating to `schemaVersion: "2"`, replace v1 fields with their v2 equivalents" (from the docs):

| v1 | v2 |
|---|---|
| `credentials.sources.<id>` | `credentials:` list entry with `service` |
| `network.allowedDomains` / `deniedDomains` | `permissions.network.allow` / `deny` |
| `network.serviceDomains` / `serviceAuth` | `credentials[].apiKey.inject` |
| `network.publishedPorts` / `publishedPorts` | top-level `ports` |
| standalone `oauth:` block | `credentials[].oauth` |
| `oauth.skipIfEnv` | Accepted but ignored |
| `environment.proxyManaged` | `credentials[].apiKey.proxyManaged` |
| `memory` / `agentContext` | `agentInstructions.content` |
| `kind: agent` / `agent:` block | `kind: sandbox` / `sandbox:` block |
| `sandbox.aiFilename` | `agentInstructions.filename` |
| `sandbox.entrypoint.run` | `sandbox.entrypoint` |
| `sandbox.entrypoint.args` | `sandbox.command.default` |
| `sandbox.entrypoint.ttyArgs` | `sandbox.command.interactive` |
| `tmpfs:` | `volumes:` entries with `type: tmpfs` |
| `volumes:` (mapping form) | `volumes:` sequence (`- path: <path>`) |
| `commands:` / `commands.initFiles` | `setup:` / `setup.files` |
| `settings:` / `kitDir` / `persistence` | Removed |

"Credential discovery also moved out of the kit in v2: a kit declares which credentials it needs and how to inject them, but where each value comes from is controlled by the user through credential bindings." (from the docs) The v1 names still show through in 0.46.0: `init files` in `inspect`, and `commands: initFiles[0].path` in `bad7`'s error.

"`mixins` and `sandbox.build` are accepted by the parser, but runtime support is pending. A kit that sets `sandbox.build` must also set `sandbox.image`." (from the docs)

### v2 to v3

"Select a v3 workload, convert or replace its mixins, and create a separate sandbox with a different `--name`. Use the explicit workload reference in place of the built-in shortcut. Every selected kit must use v3." (from the docs) "Changing `schemaVersion` alone doesn't convert a kit. Separate reusable image content from sandbox initialization, and declare runtime capabilities" (from the docs):

| V2 surface | V3 equivalent (from the docs) |
|---|---|
| `kind: sandbox` | `kind: workload` with a Dockerfile recipe |
| `sandbox.image` | Dockerfile `FROM` |
| `sandbox.entrypoint`, `sandbox.command`, `environment.variables` | Dockerfile `ENTRYPOINT`, `CMD`, and `ENV` |
| `extends` | A mixin for composition, or a derived workload image with its own descriptor |
| `setup.install` | Dockerfile `RUN` for reusable content; lifecycle `install` for sandbox initialization |
| `setup.startup` and `setup.files` | Lifecycle capability `startup` and `files` |
| `setup.files[].onlyIfMissing: true` | Lifecycle `files[].overwrite: false` |
| Automatic `files/home/` and `files/workspace/` injection | Dockerfile `COPY`, with lifecycle hooks for destinations provided by runtime mounts |
| `permissions.network` and `credentials` | Network-policy and credential capabilities |
| `agentInstructions` | Agent-context capability |

`lint-tools` in v3 is a mixin. `apt-get install shellcheck` moves into a recipe stage, with the binary copied onto `FROM scratch` (a v3 mixin can't run `apt-get` on the workload's layers). `rules.json` goes into the image with `COPY --chown=1000:1000` into a stage, and `.lintignore`, which lands in a runtime mount, becomes a lifecycle file. The network rules and the credential become capabilities, and the instruction becomes `agent-context@1`. The last lesson built each of those.

"Running an existing sandbox keeps its recorded configuration. It doesn't migrate the kit composition." (from the docs) A sandbox created from v2 kits stays v2 until you create a new one.

```quiz
id: v2-to-v3
question: "A v2 kit uses `setup.files` with `onlyIfMissing: true` to seed a config file the user may edit. What is the v3 equivalent?"
options:
  - text: "A lifecycle capability file with `overwrite: false`"
    correct: true
  - text: "A Dockerfile `COPY` into the image"
    why: "That bakes the file into a layer. A runtime mount can hide it, and it isn't a write-if-missing at start."
  - text: "`agent-context@1` with `contentFile`"
    why: "That's for agent instructions, not arbitrary files."
  - text: "The same `setup.files` block, with `schemaVersion: \"3\"`"
    why: "Changing `schemaVersion` alone doesn't convert a kit. v3 has no `setup` block."
explain: "v3's lifecycle capability has `install`, `startup` and `files`, and a file's `overwrite: false` keeps what's already there, as `onlyIfMissing: true` did."
```

## Practice

```checklist
id: kits-v2-checklist
title: Before you share a v2 kit
intro: Run through this list for every v2 kit you publish.
items:
  - id: validate
    text: "`sbx kit validate` passes with no warnings, and `--json` shows `\"warnings\": []`."
  - id: args
    text: "Every argument has a `default` or `required: true`, and an `enum` or `pattern` for anything a user types. No secrets in arguments."
  - id: placeholders
    text: "Every `${{ kit.args.* }}` placeholder is quoted."
  - id: network
    text: "Every domain a credential injects into is also in `permissions.network.allow`, and anything that must stay blocked is in `deny`."
  - id: order
    text: "Install commands use files only from `files/home/`, by absolute path."
  - id: startup
    text: "Startup commands are idempotent and don't prompt, and nothing the agent reads at launch depends on them."
  - id: managed
    text: "No file targets a path the built-in agents manage."
  - id: version
    text: "`version:` in the spec matches the tag you push."
  - id: sign
    text: "Pushed with `--sign`, verified with `sbx kit verify`, and `kit.sig.bundle` committed if the kit is shared from Git."
```

```mistakes Common mistakes
- **Pushing to a plain-HTTP registry.** `sbx` only speaks HTTPS, and `localhost` gets no exception. Serve TLS, and add the CA to the system trust store.
- **Expecting `sbx kit pull` to return a kit.** For v2 it saves only the files layer as a `.tar.gz`; the spec is the config blob. Pass the reference to `sbx` instead.
- **Re-pushing a signed tag without `--sign`.** Every push is a new digest, and the signature stays on the old one. `verify` then says `kit is not signed`.
- **Bumping the tag but not `version:`.** The version annotation comes from the spec, not from the tag.
- **Relying on `--kit-arg` to beat a file.** Only for the same scope. A value scoped to the kit, in a file, beats a shared flag.
- **A v1 field under `schemaVersion: "2"`.** It's a decode error, not a warning. Migrate every field with the table.
- **A child that sets `sandbox.command`.** It replaces the whole inherited tail, including the parent's flags after the binary.
- **Reading a workspace file from `setup.install`.** Workspace files land last. Ship it under `files/home/`.
- **Setting `PATH` or an `SBX_` variable in `environment`.** Validation accepts it, and the runtime may override it. Use `/etc/sandbox-persistent.sh` for `PATH`.
- **Signing a ZIP.** It can't carry a signature, and `kit.requireSignature` refuses every ZIP.
- **Trusting the summary for `locked` and `security`.** `inspect` doesn't print them. Read the spec.
```
