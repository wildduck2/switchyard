---
id: sandbox-kits
title: Sandbox kits
summary: "Build, compose and publish v3 sandbox kits. A kit is a YAML descriptor that the docker/sandbox-kit:3 BuildKit frontend turns into an ordinary image. Write workloads, mixins and kit sets in all four authoring forms. Declare what a kit offers and needs with provides, requires, args and capabilities, and read every error the frontend gives. Keep a mixin's home directories owned right and meet the sbx@1 platform floor. Merge a set and predict what survives. Read the published manifest and check it with kit-tck. Then run, combine, parameterize, restrict and verify kits with sbx."
minutes: 80
objectives:
  - Explain what a kit is, the workload, mixin and set kinds, and why a v3 kit can't be combined with the built-in v2 agents
  - Author kits in the four forms, with provides, requires, integrates, conflicts, args and capabilities, and read the frontend's errors
  - Build a workload that meets the sbx@1 platform floor, and a mixin whose layers leave /home to root and /home/agent to uid 1000
  - Compose a kit set, pin or re-export its components' arguments, and predict what the merge keeps, drops and refuses
  - Read a published kit's manifest, annotations, staged sources and derived provides, and check it with kit-tck
  - Run, combine, parameterize, restrict and verify kits with sbx
sources:
  - title: Kits
    url: https://docs.docker.com/ai/sandboxes/customize/
  - title: Use kits
    url: https://docs.docker.com/ai/sandboxes/customize/use-kits/
  - title: Author kits
    url: https://docs.docker.com/ai/sandboxes/customize/author/
  - title: Base images
    url: https://docs.docker.com/ai/sandboxes/customize/author/base-images/
  - title: Build an agent workload
    url: https://docs.docker.com/ai/sandboxes/customize/author/build-an-agent/
  - title: Build a tool mixin
    url: https://docs.docker.com/ai/sandboxes/customize/author/tool-mixins/
  - title: Compose a kit set
    url: https://docs.docker.com/ai/sandboxes/customize/author/kit-sets/
  - title: Kit authoring patterns
    url: https://docs.docker.com/ai/sandboxes/customize/author/patterns/
  - title: Build and distribute kits
    url: https://docs.docker.com/ai/sandboxes/customize/author/distribute/
resources:
  - title: "Sandbox Kit Specification v3"
    url: https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md
    kind: spec
    note: "The authoritative grammar: forms, fields, composition, args, capabilities, publishing, set merging and the OCI layout."
  - title: "Well-known capability types"
    url: https://github.com/docker/sandbox-kit-spec/tree/main/docs/spec/capabilities/com.docker.sandbox
    kind: spec
    note: "One page per capability, with its config schema, what a runtime must do, and how it composes and gates."
  - title: "docker/sandbox-kit-spec"
    url: https://github.com/docker/sandbox-kit-spec
    kind: tool
    note: "The spec, the frontend's source, kit-tck releases with checksums, and the examples this lesson's kits follow."
  - title: "Kit examples"
    url: https://github.com/docker/sandbox-kit-spec/tree/main/examples
    kind: lab
    note: "Complete kits to read and adapt: claude-mixin, gh, motd and more."
  - title: "create-kit-v3 recipes"
    url: https://github.com/docker/sandbox-kit-spec/blob/main/skills/create-kit-v3/RECIPES.md
    kind: guide
    note: "Idioms for writing kits, including the home-ownership traps and the stage-then-copy fix."
  - title: "Custom Dockerfile syntax"
    url: https://docs.docker.com/build/buildkit/frontend/
    kind: docs
    note: "How a `# syntax=` line selects a BuildKit frontend image, which is how a kit descriptor builds with `docker buildx build`."
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: spec
    note: "The org.opencontainers.image.* keys a published kit carries beside its own."
---

A **kit** packages software and configuration for a sandbox. It is one ordinary container image that carries two things: the files the sandbox needs, in its layers, and a YAML **descriptor** in its manifest that says what the kit needs from the sandbox. That can be network access, credentials, setup commands or instructions for the agent. `sbx` reads the descriptor when it creates a sandbox and applies it. `docker run` ignores the descriptor and runs the files.

You met kits already: `sbx run claude` runs Docker's built-in Claude Code kit. This lesson is about the current format, **v3**. It covers how to run kits someone else published, how to write your own, how the build frontend checks and publishes them, and how to read what it produced. The older v2 format, which the built-in agents still use, has its own lesson next.

Sandboxes need a microVM that the lab's node can't run, so the `sbx` parts of this lesson use the docs and captured output. Everything about building and publishing a kit runs in the node: the frontend is a BuildKit frontend, `docker buildx build` drives it, and the lab has a registry and `kit-tck`, the specification's conformance checker. Every build, manifest and error below was captured there, with `docker/sandbox-kit:3` resolving to frontend **3.0.0-m.6** and kit-tck 3.0.0-m.6.

## What a kit is

The descriptor names the kit's **kind**. There are two kinds of kit, plus one authoring-only kind that becomes one of them:

| Kind | What it supplies | How you use it (from the docs) |
| --- | --- | --- |
| `workload` | The base environment, a whole root filesystem, and the command to run: an agent or a shell | Pass it to `sbx run` or `sbx create` |
| `mixin` | Additional tools, configuration or runtime behavior: a delta laid over a workload | Add it with `--kit` |
| `set` | A list of published kits merged into one, plus settings for the combination | Publishes as a `workload` if it contains one, otherwise as a `mixin` |

A sandbox always has exactly one workload. Mixins are added on top:

```console runnable
$ sbx run me/my-agent-kit:latest --kit me/my-mixin:latest
```

"The workload supplies the environment and launch command. The mixin adds its tools and configuration to that environment." (from the docs)

A published kit is identified by its image reference, such as `docker.io/docker/sbx-kit-codex:0.155.1`. There is no name field inside the descriptor. The specification leaves that out on purpose: "the descriptor carries no top-level identity name on purpose" (from the spec). Where `sbx` needs a short name for a kit, which it calls a **handle**, it takes it from the reference.

### Versions: v3 and the built-in agents

"This page covers v3 kits, which require `sbx` v0.45 or later" (from the docs). Versions don't mix inside one sandbox:

- "V3 kits cannot be combined with v1 or v2 kits in the same sandbox. To use v3, select a v3 workload and use v3 for every mixin you add." (from the docs)
- "The built-in agent names, such as `claude` and `codex`, select v2 kits. You can't add a v3 mixin to these built-ins. For example, `sbx run claude --kit ./some-v3-mixin` fails because it mixes kit versions." (from the docs)

So a v3 mixin needs a v3 workload, named by its image, a local path or a Git reference. Docker publishes v3 workloads such as `docker.io/docker/sbx-kit-codex:0.155.1` and `docker.io/docker/sbx-kit-shell:1.0.0`. `sbx kit inspect` reads one without creating anything:

```console runnable
$ sbx kit inspect docker.io/docker/sbx-kit-codex:0.155.1

  Name:           sbx-kit-codex
  Kind:           sandbox
  Schema:         v3
  Display:        Codex
  Description:    OpenAI Codex CLI, OpenAI's agentic coding CLI.
  Binary:         codex
  Template:       docker.io/docker/sbx-kit-codex@sha256:f808ef79b5aae10dcfd896dc898e16cbfd806bcd16c9699d208ccb99001eaf76
  AI File:        AGENTS.md
  Run Options:    --dangerously-bypass-approvals-and-sandbox

  Policies:
    Network:      16 allow, 0 deny
    Credentials:  1 sources
    Commands:     1 install, 2 startup, 0 init files
```

Line by line:

- **`Name`** is the handle: the last part of the repository name, `sbx-kit-codex`.
- **`Kind: sandbox`** is how `sbx` v0.46.0 prints a v3 workload. `sandbox` is v2's word for the same thing. The v3 spec calls it "the pre-rename spelling of `workload`", which "consumers MAY accept … on published Kits, authors MUST NOT write it" (from the spec).
- **`Schema: v3`** is the descriptor's `schemaVersion`.
- **`Binary`** is the program the workload launches, taken from the image's entrypoint.
- **`Template`** is the image that becomes the sandbox, pinned by digest.
- **`AI File`** is the instruction file the workload owns, `AGENTS.md` for Codex.
- **`Run Options`** are the arguments the launch passes to the agent. This workload turns off Codex's own approvals and sandbox, because the microVM is the sandbox.
- **`Policies`** count what the descriptor asks for. Network is 16 allow rules. Credentials is 1 source, the OpenAI key. Commands is 1 install hook and 2 startup hooks.

`sbx kit inspect --json` prints the same kit in the internal form `sbx` works with, which still uses v2's field names (`sandbox`, `agentInstructions`, `permissions`). Here is the start of the shell workload's output:

```console runnable
$ sbx kit inspect docker.io/docker/sbx-kit-shell:1.0.0 --json
{
  "schemaVersion": "3",
  "kind": "sandbox",
  "name": "sbx-kit-shell",
  "displayName": "Shell",
  "description": "A plain shell sandbox on the shell-docker template — bash, git, apt, Docker, plus common CLI tooling (curl, gh, jq, make, gcc, Python, Node). The base workload agent mixins layer onto; it ships no agent and declares no credentials.",
  "sourceURL": "https://github.com/docker/sandbox-kit-spec",
  "sandbox": {
    "image": "docker.io/docker/sbx-kit-shell@sha256:367c9a4b3fd550f777e1d57cc53550afb4a1385055d79111acf6f996272ff6de",
    "entrypoint": [
      "bash"
    ],
    "command": {
      "default": [
        "-l"
      ]
    }
  },
  …
```

The shell workload is the base the docs use for trying mixins. It "ships no agent and declares no credentials" (from its description), so a mixin you add to it has nothing to collide with.

```quiz
id: kit-versions
question: "A colleague runs `sbx run claude --kit docker.io/acme/lint-mixin:1.0.0`. The mixin's descriptor starts with `schemaVersion: \"3\"`. What happens, and what should they run instead?"
options:
  - text: "It fails, because `claude` selects a v2 kit. Pick a v3 workload such as `docker.io/docker/sbx-kit-shell:1.0.0` and add the mixin to it"
    correct: true
  - text: "It works: `sbx` converts the mixin to v2 when it creates the sandbox"
    why: "Nothing converts between versions. The docs give this exact command as one that fails."
  - text: "It works, but the mixin's capabilities are ignored"
    why: "It doesn't create a sandbox at all. The kit versions are checked before anything runs."
  - text: "It fails until they run `sbx kit add` on the sandbox afterwards"
    why: "`sbx kit add` can't add mixins to v3 sandboxes, and the versions would still differ."
explain: "The built-in names are shortcuts for v2 kits. A v3 mixin needs a v3 workload, named by an image reference, a local path or a Git URL."
```

## Use kits with sbx

### Run a kit and choose its source

"The built-in agent names are shortcuts for kit references. To run another kit, replace the agent name with that kit's reference" (from the docs):

```console
$ sbx run docker.io/docker/sbx-kit-codex:0.155.1 --name codex-v3-kit
```

A kit reference can point to one of three kinds of source, and mixins added with `--kit` accept the same three (from the docs):

| Source | Example reference |
| --- | --- |
| Published image | `docker.io/my-org/agent-kit:1.0.0` |
| Local directory | `./my-agent` |
| Git repository | `git+https://github.com/<ORG>/<REPOSITORY>.git#ref=<COMMIT>&dir=my-agent` |

- **A published image** is pulled.
- **A local directory or a Git source** is built by `sbx` when it creates the sandbox. "Builds with unchanged source content and supplied kit arguments reuse cached results" (from the docs). The build runs in a shared builder sandbox. `sbx kit builder --help` explains it (from the help): "Source-form kit builds (a local directory or git reference) run inside a shared builder sandbox named sbx-kit-builder, created on first use. Its Docker engine store doubles as the kit build cache, so removing the builder is how the cache is reclaimed". Its subcommands are `history`, `rm` and `status`.
- **In a Git URL**, `ref` selects the revision and `dir` selects the kit's folder. Quote the whole URL, because an unquoted `&` would send the shell's command to the background:

```console runnable
$ sbx run "git+https://github.com/<ORG>/<REPOSITORY>.git#ref=<COMMIT>&dir=my-agent"
```

`sbx run --help` states a rule for local sources: they "must be explicit paths such as ./my-kit or ../my-kit.zip; bare values" are read as agent or sandbox names (from the help). `my-kit` alone means a sandbox called my-kit. `./my-kit` means the directory.

Remote sources are restricted. By default only Docker Hub is allowed. The four kit settings show the defaults, on a fresh `sbx` v0.46.0:

```console runnable
$ sbx settings get kit.allowedSources; sbx settings get kit.allowLocalKits; sbx settings get kit.requireSignature; sbx settings get kit.trustedSigners
["docker.io/"]
true
false
[{"identityRegexp":"^.*@docker\\.com$","issuer":"https://accounts.google.com"}]
```

- **`kit.allowedSources`** lists the prefixes a remote reference must start with, matched "at path-segment boundaries" (from the docs). The value is a whole JSON list, so to add a Git publisher you write out every prefix you want to keep:

```console runnable
$ sbx settings set kit.allowedSources '["docker.io/","github.com/docker/"]'
```

- **`kit.allowLocalKits`** covers local directories (and v2 ZIP files) separately. It defaults to `true`, and an organization that wants only reviewed, published kits sets it to `false`.
- **`kit.requireSignature`** and **`kit.trustedSigners`** are covered under signatures below.

### Reuse a sandbox

"A sandbox keeps the kit configuration it was created with" (from the docs). Name it again to go back:

```console
$ sbx run --name codex-v3-kit
```

`sbx run --help` explains what happens with a name that already exists (from the help): it runs the sandbox "that name when it exists and creates it otherwise. A launch that bakes a kit template (a sandbox kit or a mixin with build content) always creates fresh". To try another workload, another mixin combination or another argument value, create a sandbox with a different name. "Restarting an existing sandbox won't pick up your edits" (from the docs), and neither does running it again by name.

### Runtime access and instructions

A kit asks for what its tools need: network rules, credentials and setup commands. Asking isn't the same as getting, in three ways:

- **Credentials take two steps.** "If you use an API key, store it on your host and approve the kit's request to use it. These are separate steps: storing a secret doesn't give a third-party kit permission to use it." (from the docs) The approval is the **binding** in `~/.config/sbx/credentials.yaml` from the configuration lesson. For proxy-managed credentials, "the proxy adds the credential to outgoing requests. The credential value stays on your host and isn't exposed inside the sandbox" (from the docs).
- **Network rules are capped by your policy.** "Kit allow rules can't grant access beyond your organization's policy" (from the docs). A kit's `allow` entry only helps if the sandbox's policy also permits the host.
- **Instructions go outside the workspace.** "The workload chooses the instruction file, and mixins add their guidance to it. Docker Sandboxes writes that file outside your workspace, leaving your project's instructions intact." (from the docs) The spec says where: "the workspace directory's sibling, not a file inside it: a workspace is usually the user's own checkout" (from the spec).

### Add and combine mixins

Add a mixin with `--kit` when you create the sandbox, and repeat the flag for more:

```console runnable
$ sbx run docker.io/docker/sbx-kit-codex:0.155.1 --name codex-tools \
    --kit docker.io/<NAMESPACE>/company-cli:1.0.0
```

`sbx run --help` describes the flag: "`--kit strings` (Experimental) Additional kit reference (must be a mixin; directory, ZIP, git, or OCI). Can be specified multiple times" (from the help). Its rules:

- **A mixin, not a workload.** A sandbox has one workload, the positional argument.
- **Chosen at creation.** "For v3 kits, you choose the mixins when you create the sandbox. … The `sbx kit add` command can't add mixins to an existing v3 sandbox." (from the docs) A new combination means a new sandbox, and "the new sandbox doesn't inherit changes or kit volume data from the previous sandbox" (from the docs). `sbx kit add` exists for v2 sandboxes, where it recreates the container "with the new kit appended to its original kit list, preserving kit-owned volumes" (from the help).
- **No duplicates.** "Avoid adding a kit that's already in the set. If two kits provide the same feature, Docker Sandboxes can reject the combination." (from the docs) A mixin that installs Claude Code and a workload that already has Claude Code both provide `claude`, and the combination fails. You'll see that error from the build side below.
- **Order doesn't matter.** Kits declare what they need and provide, and "Docker Sandboxes applies the gojq mixin before the mixin whose scripts need it, regardless of the order of your `--kit` flags. If you leave out gojq, sandbox creation fails." (from the docs)

A `requires` entry is a check, not an install: "Docker Sandboxes doesn't download a kit for you based on this entry" (from the docs). With `--kit`, the kits are checked and combined when the sandbox is created. With a set, that happens when the publisher builds it, and "the published kit includes a record of the exact components used, identified by their image digests" (from the docs).

### Pass arguments to kits

A kit can declare **arguments**, such as a linter's mode, that you set when you create the sandbox:

```console runnable
$ sbx run docker.io/<NAMESPACE>/codex-tools:1.0.0 \
    --name codex-tools-fix --kit-arg lint_mode=fix
```

The flag's help text is exact about scope (from the help): "`--kit-arg stringArray` (Experimental) Value for an argument the kit declares, as name=value for every kit or kit.name=value for one (can be repeated)".

- **`name=value`** goes to every selected kit that declares `name`.
- **`<handle>.name=value`** goes to one kit, and it wins over a value given to all kits.

The handle comes from the reference (from the docs):

| Kit source | Handle |
| --- | --- |
| Published image | Final part of the repository name, such as `codex-tools` |
| Local directory | Directory name |
| Git repository | Selected subdirectory name, or repository name if no subdirectory is selected |

So `docker.io/acme/codex-tools:1.0.0` takes `--kit-arg codex-tools.lint_mode=fix`, and `./claude-team` takes `--kit-arg claude-team.model=opus`.

`--kit-args-file <FILE>` reads one `name=value` per line (prefixes allowed), and "`--kit-arg` overrides" (from the help). The kits-v2 lesson runs one with a comment line and a blank line.

Two limits (from the docs):

- **Values aren't secret.** "Argument values are plain text and can be recorded in shell history and sandbox state. Use stored credentials for secrets."
- **Not every setting is an argument you can change.** "For a kit set, you can change only the arguments the author has exposed. Other component arguments are fixed when the set is published." And "Settings chosen during the image build, such as a tool's version, require rebuilding the image."

### Verify signatures and debug

A signed kit can be checked against the identity that signed it. For keyless (Sigstore) signatures you name the identity and its OIDC issuer. For key-based ones you give the public key (from the docs):

```console
$ sbx kit verify docker.io/<NAMESPACE>/my-kit:1.0.0 \
    --certificate-identity <SIGNER_IDENTITY> \
    --certificate-oidc-issuer <ISSUER_URL>
$ sbx kit verify --key cosign.pub docker.io/<NAMESPACE>/my-kit:1.0.0
```

Without either, `verify` refuses to guess:

```console runnable
$ sbx kit verify docker.io/docker/sbx-kit-shell:1.0.0
error: keyless verification requires --certificate-identity or --certificate-identity-regexp (or --key for a key-based signature)
  try: sbx kit verify --help
```

To make `sbx` refuse unsigned kits, set the trusted signers, then turn on the requirement (from the docs):

```console
$ sbx settings set kit.trustedSigners \
    '[{"identity":"release-bot@example.com","issuer":"https://accounts.google.com"}]'
$ sbx settings set kit.requireSignature true
```

The default `trustedSigners` trusts `identityRegexp: ^.*@docker\.com$` with Google as the issuer, which covers kits Docker's staff sign. There's one v3 limit: "V3 source directories and Git sources don't support the source-signing workflow. Use a signed OCI image when signatures are required." (from the docs) The kits-v2 lesson signs a kit with a key, verifies it, breaks the signature and runs the policy against a real CLI.

When a tool is missing or a request fails, look inside the running sandbox and at the proxy's decisions (from the docs):

```console
$ sbx exec <SANDBOX> -- which <TOOL>
$ sbx exec <SANDBOX> -- cat /home/agent/.config/<TOOL>/settings.json
$ sbx policy log
```

"The policy log shows outbound requests and the rules they matched" (from the docs). A blocked registry or API host shows up there with the rule that stopped it.

```quiz
id: kit-arg-handle
question: "You create a sandbox from `./claude-team` with `--kit docker.io/acme/lint:2.0.0`. Both kits declare an argument called `mode`. You want lint in fix mode and claude-team left at its default. Which flag?"
options:
  - text: "`--kit-arg lint.mode=fix`"
    correct: true
  - text: "`--kit-arg mode=fix`"
    why: "Without a prefix the value goes to every kit that declares `mode`, claude-team included."
  - text: "`--kit-arg docker.io/acme/lint.mode=fix`"
    why: "The handle of a published image is the last part of its repository name, `lint`, not the whole reference."
  - text: "`--kit-arg lint:2.0.0.mode=fix`"
    why: "The tag isn't part of the handle."
explain: "A prefixed value targets one kit by its handle, and it overrides an unprefixed value given to all of them."
```

## Build a kit

### The descriptor and the frontend

A kit starts as a directory. The usual layout, from the docs, is a descriptor and a Dockerfile with the same filename stem, plus whatever files they use:

```text
my-kit/
├── my-kit.yaml
├── my-kit.dockerfile
├── context.md
└── files/
    └── settings.json
```

The descriptor's first line is always the same:

```yaml
# syntax=docker/sandbox-kit:3
```

That line is what makes a YAML file buildable. You met `# syntax=` in the Dockerfile lessons: it tells BuildKit which **frontend** image turns the file into build steps. A normal Dockerfile gets `docker/dockerfile`. A kit descriptor gets `docker/sandbox-kit:3`, a frontend that "validates the descriptor, builds the content, and publishes both as one image" (from the spec). You build it with the ordinary `docker buildx build`, passing the descriptor to `-f` and the kit's directory as the context (from the docs):

```console
$ docker buildx build -f my-kit/my-kit.yaml -t my-kit:dev my-kit/
```

The directory matters: it is the build context, so the Dockerfile, `context.md` and anything the Dockerfile copies must be inside it.

Here is a complete one-file mixin, `greet/greet.yaml`. It installs a script that prints a greeting, with the name chosen at build time:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
displayName: Greet
args:
  name:
    default: world
    pattern: '^[a-z]+$'
    buildArg: GREET_NAME
provides: ["greet@1.0.0"]
build: |
  FROM scratch
  ARG GREET_NAME
  COPY --chmod=755 <<EOT /usr/local/bin/greet
  #!/bin/sh
  echo "hello ${GREET_NAME}"
  EOT
```

Field by field:

- **`schemaVersion: "3"`** is required and must be exactly the string `"3"`. Quote it: a bare `3` is a number, and the field is a string.
- **`kind: mixin`**: this kit adds files to someone else's workload.
- **`displayName`** is a label for people.
- **`args.name`** declares one argument. Its `default` is `world`, `pattern` is a regular expression the whole value must match, and `buildArg: GREET_NAME` hands the value to the Dockerfile as the build argument `GREET_NAME`.
- **`provides: ["greet@1.0.0"]`** names what this kit offers other kits, with a version.
- **`build: |`** is a whole Dockerfile inside the YAML. `FROM scratch` starts from an empty filesystem. `ARG GREET_NAME` receives the value. The `COPY <<EOT` heredoc writes a file whose contents are the lines up to `EOT`, and `--chmod=755` makes it executable. Because the heredoc delimiter is unquoted, `${GREET_NAME}` is replaced at build time.

The lab's registry is a `registry:3` container on the node, listening on port 5000. Start it once, and every push in this lesson goes to it (`docker run -d` prints the new container's ID):

```bash runnable
docker run -d --name registry -p 5000:5000 registry:3
```

Build it with the name `kits` and push it to the lab's registry. With `--progress=plain` every step prints, and a `grep` keeps the step names:

```console runnable
$ docker buildx build --progress=plain -f greet/greet.yaml --build-arg name=kits -t localhost:5000/lab/greet:1.0.0 --push greet 2>&1 | grep -E "^#[0-9]+ (\[|docker-image|pushing|exporting to image)|DONE [0-9.]+s$|^ERROR" | grep -v -E "^#[0-9]+ (DONE|CACHED)"
#1 [internal] load build definition from greet.yaml
#3 docker-image://docker.io/docker/sandbox-kit:3@sha256:72f3dbc001c56941166d1c24077111a0e9708df981c9db58d7f503b02897bb02
#4 [internal] load kit descriptor greet.yaml · sandbox-kit 3.0.0-m.6 (fbd51695)
#5 [kit] inline build block
#6 [internal] load .dockerignore
#7 [internal] preparing inline document
#8 [1/1] COPY --chmod=755 <<EOT /usr/local/bin/greet
#9 [kit] stage sources /usr/share/sandbox/kit/greet
#10 exporting to image
#10 pushing layers 0.0s done
#10 pushing manifest for localhost:5000/lab/greet:1.0.0@sha256:1c815da537ec984a9f92b441b9f7030b51229663c76fc3a6d6831a13fcfee9a6
#10 pushing manifest for localhost:5000/lab/greet:1.0.0@sha256:1c815da537ec984a9f92b441b9f7030b51229663c76fc3a6d6831a13fcfee9a6 0.0s done
```

Step by step:

- **`#1`** reads `greet.yaml`. BuildKit only looks at the first line here, finds `# syntax=`, and hands the rest over.
- **`#3`** pulls the frontend image `docker.io/docker/sandbox-kit:3`, pinned to the digest the tag resolved to. It's an image like any other. BuildKit runs it, and from here on it drives the build.
- **`#4`** is the frontend reading the descriptor. It prints its own version, `sandbox-kit 3.0.0-m.6 (fbd51695)`. This is where the descriptor is decoded and checked, and where `--build-arg name=kits` is matched against `pattern`.
- **`#5`** says the content recipe came from the `build:` block.
- **`#6` to `#8`** are the Dockerfile frontend building that recipe. `[1/1]` is the recipe's only instruction after `FROM scratch`, and `preparing inline document` is the heredoc.
- **`#9`** is the kit's own step: it stages the kit's sources into the image, under `/usr/share/sandbox/kit/greet`. The directory name is the descriptor's filename stem.
- **`#10`** exports the image and pushes it.

Notice the build argument: `--build-arg name=kits` uses the **kit's** argument name, `name`, not the Dockerfile's `GREET_NAME`. The docs say so for their tutorial kit: "This flag uses the kit argument name, `version`, which the descriptor maps to the Dockerfile's `CLAUDE_VERSION`" (from the docs). The frontend checks the value first. Here's the upstream motd kit built with a value its pattern refuses:

```console runnable
$ docker buildx build -f motd/motd.yaml --build-arg greeting=Bad1 -t localhost:5000/lab/motd:bad motd/
…
#4 [internal] load kit descriptor motd.yaml · sandbox-kit 3.0.0-m.6 (fbd51695)
ERROR: failed to build: failed to solve: kit arg "greeting": value "Bad1" does not match pattern "^[a-z]+$"
```

The build stops at `#4`, before any content is built.

`kit-tck inspect` prints what the kit carries: the descriptor and the recipe, from the files the frontend staged. The next sections read the published image piece by piece, and kit-tck gets its own section near the end:

```console runnable
$ kit-tck inspect localhost:5000/lab/greet:1.0.0
kit-tck 3.0.0-m.6 (fbd51695) · inspect · localhost:5000/lab/greet:1.0.0

linux/arm64
  descriptor  /usr/share/sandbox/kit/greet/kit.yaml
    schemaVersion: "3"
    displayName: Greet
    kind: mixin
    provides:
      - greet@1.0.0
    args:
      name:
        default: world
        pattern: ^[a-z]+$
        buildArg: GREET_NAME
    build: |
      FROM scratch
      ARG GREET_NAME
      COPY --chmod=755 <<EOT /usr/local/bin/greet
      #!/bin/sh
      echo "hello ${GREET_NAME}"
      EOT

  dockerfile  /usr/share/sandbox/kit/greet/kit.dockerfile
    FROM scratch
    ARG GREET_NAME
    COPY --chmod=755 <<EOT /usr/local/bin/greet
    #!/bin/sh
    echo "hello ${GREET_NAME}"
    EOT

```

- **`linux/arm64`** is the one platform in this image, the node's.
- **`descriptor`** is the descriptor as the image carries it. The recipe is kept whole, including its `build:` block.
- **`dockerfile`** is the recipe, staged as its own file, `kit.dockerfile`, whatever form it was written in. It holds `${GREET_NAME}` as written, not `kits`: the value is in the built file, `/usr/local/bin/greet`, not in the recipe.

### The four authoring forms

"A Kit's declarations and its content recipe pair in one of four ways. All four produce the same kind of artifact — an ordinary OCI image, read the same way — so the first three are an authoring choice and nothing more." (from the spec) The lab built one kit in each form.

**1. A companion pair.** `<stem>.yaml` holds the descriptor, and `<stem>.dockerfile` beside it holds the recipe. The frontend finds the Dockerfile by the shared stem. Here is the lab's `labtool` mixin, three files in `labtool/`. First the recipe, `labtool.dockerfile`:

```dockerfile
FROM scratch
ARG LABTOOL_VERSION
COPY --chmod=755 <<SCRIPT /usr/local/bin/labtool
#!/bin/sh
mode=\$(cat /home/agent/.config/labtool/mode 2>/dev/null || echo unset)
echo "labtool ${LABTOOL_VERSION} mode=\$mode"
SCRIPT
```

The heredoc is unquoted, so the Dockerfile frontend expands variables in it at build time. `${LABTOOL_VERSION}` becomes the version. `\$` escapes a dollar sign the script needs at run time, so `\$(cat …)` and `\$mode` land in the file as `$(cat …)` and `$mode`. Here is the built script:

```console runnable
$ crane export --platform $P localhost:5000/lab/labtool:1.2.0 - | tar -xOf - usr/local/bin/labtool
#!/bin/sh
mode=$(cat /home/agent/.config/labtool/mode 2>/dev/null || echo unset)
echo "labtool 1.2.0 mode=$mode"
```

`$P` in these commands is the node's platform, `linux/arm64` or `linux/amd64`, set with `P=linux/$(docker version -f '{{.Server.Arch}}')`. The publishing section explains why `crane` needs it for kits. To keep every `$` literal instead, quote the delimiter: `<<'EOT'`. The lint kit in this lesson's task does that.

Then the agent instructions, `labtool-context.md`:

```text
Run `labtool` to check the project. Its mode, check or fix, is in
/home/agent/.config/labtool/mode.
```

And the descriptor, `labtool.yaml`:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
displayName: Lab tool
description: A one-script tool mixin for the course
licenses: [MIT]
args:
  version:
    default: "1.2.0"
    pattern: '^[0-9]+\.[0-9]+\.[0-9]+$'
    buildArg: LABTOOL_VERSION
  mode:
    default: check
    enum: [check, fix]
provides: ["labtool@${{ kit.args.version }}"]
capabilities:
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
        allow: ['api.example.com:443']
  - type: com.docker.sandbox/credential@1
    optional: true
    description: Lab API access for labtool
    config:
      service: labapi
      phase: runtime
      apiKey:
        name: LAB_API_KEY
        proxyManaged: true
        inject:
          - {domain: api.example.com, header: Authorization, format: "Bearer %s"}
  - type: com.docker.sandbox/lifecycle@1
    config:
      files:
        - path: /home/agent/.config/labtool/mode
          content: "${{ kit.args.mode }}"
  - type: com.docker.sandbox/agent-context@1
    config:
      contentFile: ./labtool-context.md
```

The capabilities get their own section. For now, look at the build, which has two more steps than greet's:

```console runnable
$ docker buildx build -f labtool/labtool.yaml -t localhost:5000/lab/labtool:1.2.0 --push labtool/
#0 building with "default" instance using docker driver
#1 [internal] load build definition from labtool.yaml
#3 docker-image://docker.io/docker/sandbox-kit:3@sha256:72f3dbc001c56941166d1c24077111a0e9708df981c9db58d7f503b02897bb02
#4 [internal] load kit descriptor labtool.yaml · sandbox-kit 3.0.0-m.6 (fbd51695)
#5 [internal] load guidance labtool-context.md
#6 [internal] load build definition from labtool.dockerfile
#7 [internal] load .dockerignore
#8 [internal] preparing inline document
#9 [1/1] COPY --chmod=755 <<SCRIPT /usr/local/bin/labtool
#10 [kit] stage guidance /usr/share/sandbox/kit/labtool/labtool-context.md
#11 [kit] stage sources /usr/share/sandbox/kit/labtool
```

(This shows the step lines of the plain log, without the progress and push lines.)

- **`#5 load guidance labtool-context.md`**: the frontend read the file named by `contentFile`.
- **`#6 load build definition from labtool.dockerfile`**: it found the companion by its stem.
- **`#10 stage guidance`**: it copied the context file into the image, beside the staged sources.

"A named recipe that does not exist is an **error**; a missing conventional companion just means a declaration-only kit." (from the spec) If you forget the Dockerfile, a mixin builds anyway, with no content.

**2. An inline `build:` block.** The recipe is in the descriptor, like greet. Docker's upstream `motd` example is the reference single-file kit. Here is its descriptor as staged in the image:

```console runnable
$ crane export --platform $P localhost:5000/lab/motd:1.0.0 - | tar -xOf - usr/share/sandbox/kit/motd/kit.yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
displayName: MOTD
description: Single-file kit — the content recipe lives in the inline
  build block instead of a companion Dockerfile

kind: mixin
provides: ["motd"]
version: "1.0.0"

args:
  greeting:
    default: world
    pattern: "^[a-z]+$"
    buildArg: GREETING

build: |
  FROM busybox:1.37 AS build
  ARG GREETING
  RUN mkdir -p /out/etc && echo "hello ${GREETING}" > /out/etc/motd

  FROM scratch
  COPY --from=build /out/ /
```

The recipe is a two-stage build. The `build` stage runs a real shell in busybox to write `/out/etc/motd`. The final stage starts from `scratch` and copies only `/out/`, so the mixin carries `etc/motd` and none of busybox. The log shows both stages:

```console runnable
$ docker buildx build -f motd/motd.yaml -t localhost:5000/lab/motd:1.0.0 --push motd/
#5 [kit] inline build block
#6 [internal] load metadata for docker.io/library/busybox:1.37
#7 [internal] load .dockerignore
#8 [build 1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#9 [build 2/2] RUN mkdir -p /out/etc && echo "hello world" > /out/etc/motd
#10 [stage-1 1/1] COPY --from=build /out/ /
#11 [kit] stage sources /usr/share/sandbox/kit/motd
```

`#9` shows `hello world`: no `--build-arg greeting=…` was given, so the default was used. `[stage-1 1/1]` is BuildKit's name for the unnamed final stage. "Full Dockerfile semantics apply, including a foreign `# syntax=` first line, because the frontend hands the block to the Dockerfile frontend verbatim." (from the spec)

**3. A recipe named with `dockerfile:`.** A descriptor can name its Dockerfile instead of relying on the stem. The lab's `named/named.yaml` says `dockerfile: tool.Dockerfile`, and `named/tool.Dockerfile` writes `/etc/named`:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
version: "1.0.0"
provides: ["named"]
dockerfile: tool.Dockerfile
```

```console runnable
$ docker buildx build -q -f named/named.yaml -t localhost:5000/lab/named:1.0.0 --push named >/dev/null && crane export --platform $P localhost:5000/lab/named:1.0.0 - | tar -tf - | sort
etc
etc/named
usr
usr/share
usr/share/sandbox
usr/share/sandbox/kit
usr/share/sandbox/kit/named
usr/share/sandbox/kit/named/kit.dockerfile
usr/share/sandbox/kit/named/kit.yaml
```

However the recipe was named, it is staged as `kit.dockerfile` under the descriptor's stem, `named`. The path must stay inside the kit's directory:

```console runnable
$ docker buildx build -f escape/escape.yaml escape/
escape.yaml:5
--------------------
   3 |     kind: mixin
   4 |     version: "1.0.0"
   5 | >>> dockerfile: ../other.dockerfile
   6 |     
ERROR: failed to build: failed to solve: dockerfile: "../other.dockerfile" must be a relative path inside the descriptor's directory — that directory is the build's dockerfile context, so nothing outside it can be read
```

This is the shape of most descriptor errors: the file and line, the lines around it with `>>>` on the offending ones, and the reason. (The lab's captures filter a closing `--------------------` line out of some of these excerpts, this one included.)

**4. A comment descriptor.** A Dockerfile can carry its own descriptor in a `# kit:` comment block. "The file is simultaneously its own descriptor and its own recipe" (from the spec). The lab's `comment/comment.dockerfile`:

```dockerfile
# syntax=docker/sandbox-kit:3
# kit:
#   schemaVersion: "3"
#   kind: mixin
#   provides: ["note@1.0.0"]
# syntax=docker/dockerfile:1
FROM scratch
COPY <<NOTE /etc/note
a note from a comment-descriptor kit
NOTE
```

The first line picks the kit frontend. The `# kit:` block is the descriptor. The second `# syntax=` line picks the frontend for the rest of the file, the recipe. Build it by passing the Dockerfile itself to `-f`:

```console runnable
$ docker buildx build -f bad/comment/comment.dockerfile -t localhost:5000/lab/note:1.0.0 --push bad/comment/
#5 [kit] inline build block
#7 docker-image://docker.io/docker/dockerfile:1@sha256:ecfaec9ed6d810b56388c508f4121597bfbba70d41a6dfeee4d8cad5f295fc32
#8 [internal] load .dockerignore
#9 [internal] preparing inline document
#10 [1/1] COPY <<NOTE /etc/note
#11 [kit] stage sources /usr/share/sandbox/kit/comment
```

`#7` pulls `docker/dockerfile:1`, the frontend the second `# syntax=` line asked for. The block is extracted "byte-faithfully (dedent only)" (from the spec), and the rest of the file is the recipe:

```console runnable
$ crane export --platform $P localhost:5000/lab/note:1.0.0 - | tar -xOf - usr/share/sandbox/kit/comment/kit.yaml
schemaVersion: "3"
kind: mixin
provides: ["note@1.0.0"]
$ crane export --platform $P localhost:5000/lab/note:1.0.0 - | tar -xOf - usr/share/sandbox/kit/comment/kit.dockerfile
# syntax=docker/dockerfile:1
FROM scratch
COPY <<NOTE /etc/note
a note from a comment-descriptor kit
NOTE
```

The stem is the file's, `comment`. A comment-descriptor file must not also declare `build:` or `dockerfile:`, because "the file already is the recipe" (from the spec).

**5. A set's `kits:` list** is the fourth form, "the one authoring form whose recipe is not Dockerfile text" (from the spec). It gets its own section below.

A kit states its recipe in exactly one place. Two forms at once is an error:

```console runnable
$ docker buildx build -f bad/twoforms/twoforms.yaml bad/twoforms/
twoforms.yaml:4
--------------------
   2 |     schemaVersion: "3"
   3 |     kind: mixin
   4 | >>> dockerfile: other.dockerfile
   5 |     build: |
   6 |       FROM scratch
--------------------
ERROR: failed to build: failed to solve: build: and dockerfile: are both declared; a kit's content recipe lives in exactly one place
```

A mixin with no recipe at all is fine: it's **declaration-only**. The lab's `needsjq` mixin only declares a requirement and some agent instructions. Its image has one layer, holding only its staged descriptor, and an empty image config:

```console runnable
$ crane export --platform $P localhost:5000/lab/needsjq:1.0.0 - | tar -tvf -
drwxr-xr-x 0/0               0 2026-09-29 04:07 usr
drwxr-xr-x 0/0               0 2026-09-29 04:07 usr/share
drwxr-xr-x 0/0               0 2026-09-29 04:07 usr/share/sandbox
drwxr-xr-x 0/0               0 2026-09-29 04:07 usr/share/sandbox/kit
drwxr-xr-x 0/0               0 2026-09-29 04:07 usr/share/sandbox/kit/needsjq
-rw-r--r-- 0/0             212 2026-09-29 04:07 usr/share/sandbox/kit/needsjq/kit.yaml
$ crane config --platform $P localhost:5000/lab/needsjq:1.0.0 | jq "{config, rootfs}"
{
  "config": {},
  "rootfs": {
    "type": "layers",
    "diff_ids": [
      "sha256:4451cb51726ddd4a7a071946d5edb1bbe9e44f8168e0c4b4085b6aa7b1e00e26"
    ]
  }
}
```

There's no `kit.dockerfile`, because there was no recipe. A workload can't do this, because "a workload's layers are its root filesystem" (from the error):

```console runnable
$ docker buildx build -f bad/emptywl/emptywl.yaml bad/emptywl/
emptywl.yaml:1
--------------------
   1 | >>> # syntax=docker/sandbox-kit:3
   2 |     schemaVersion: "3"
   3 |     kind: workload
--------------------
ERROR: failed to build: failed to solve: workload kit emptywl.yaml has no content: a workload's layers are its root filesystem, so declare an inline build: block or a companion emptywl.dockerfile
```

```quiz
id: kit-forms
question: "`tools/jq.yaml` is a mixin descriptor with no `build:` and no `dockerfile:` field. `tools/` also holds `Dockerfile`, which downloads jq. What does `docker buildx build -f tools/jq.yaml tools/` produce?"
options:
  - text: "A declaration-only mixin with no jq in it: the companion must be named `jq.dockerfile` to be found"
    correct: true
  - text: "A mixin with jq, because the frontend falls back to a file called `Dockerfile`"
    why: "The frontend finds a companion by the descriptor's stem, `jq.dockerfile`, or by an explicit `dockerfile:` field. It doesn't look for `Dockerfile`."
  - text: "An error, because a named recipe is missing"
    why: "Nothing names a recipe here. Only a `dockerfile:` field that points at a missing file is an error."
  - text: "An error, because a mixin must have content"
    why: "A mixin may be declaration-only. It's a workload that must have content."
explain: "A missing conventional companion just means a declaration-only kit. Rename the file to `jq.dockerfile` or add `dockerfile: Dockerfile` to the descriptor."
```

## Top-level fields

The descriptor has a fixed set of top-level fields (from the spec):

| Field | What it holds |
| --- | --- |
| `schemaVersion` | Required. Exactly the string `"3"` |
| `kind` | Required. `workload`, `mixin`, or `set`. `set` exists only while authoring: publishing turns it into `workload` or `mixin` |
| `displayName`, `description` | Labels for people |
| `author` | "Display metadata only: a self-asserted claim, never identity and never a trust input" (from the spec). Identity is the registry namespace and the signature |
| `sourceUrl` | The source repository or documentation |
| `iconUrl` | An absolute **https** URL to an icon for catalogs and pickers |
| `version` | A fallback version for unversioned `provides` entries |
| `licenses` | SPDX identifiers, such as `MIT` |
| `provides`, `requires`, `integrates`, `conflicts` | What the kit offers and needs from other kits |
| `capabilities` | What the kit asks the sandbox for |
| `args` | Values chosen at build or at sandbox creation |
| `build`, `dockerfile`, `kits` | The recipe, in one of the forms above. Each excludes the other two |

Every key is `lowerCamelCase`, with acronyms written as words: `sourceUrl`, `iconUrl`, `apiKey`, `productId`. There's no `name` field: "identity is the reference a Kit is consumed by" (from the spec).

**Decoding is strict.** "Any unrecognized field anywhere in the document is an error. A misspelled key silently ignored would be a policy silently absent." (from the spec) Here is `provide:` written for `provides:`:

```console runnable
$ docker buildx build -f bad/typo/typo.yaml bad/typo/
#4 [internal] load kit descriptor typo.yaml · sandbox-kit 3.0.0-m.6 (fbd51695)
ERROR: failed to build: failed to solve: decode kit descriptor: yaml: unmarshal errors:
  line 4: field provide not found in type spec.Descriptor
```

The same applies inside capability configs. A policy with a typo fails the build instead of shipping with the rule missing.

Two more fields have rules the frontend enforces:

```console runnable
$ docker buildx build -f bad/sandboxkind/sandboxkind.yaml bad/sandboxkind/
sandboxkind.yaml:3
--------------------
   1 |     # syntax=docker/sandbox-kit:3
   2 |     schemaVersion: "3"
   3 | >>> kind: sandbox
   4 |     build: |
   5 |       FROM scratch
--------------------
ERROR: failed to build: failed to solve: kind must be "workload", "mixin", or "set", got "sandbox"
$ docker buildx build -f httpicon/httpicon.yaml httpicon/
httpicon.yaml:5
--------------------
   3 |     kind: mixin
   4 |     version: "1.0.0"
   5 | >>> iconUrl: http://example.com/icon.png
   6 |     capabilities:
   7 |       - type: com.docker.sandbox/agent-context@1
ERROR: failed to build: failed to solve: iconUrl "http://example.com/icon.png" must be an absolute https URL
```

- **`kind: sandbox`** is v2's word. `sbx` still prints it for v3 workloads, as you saw in `sbx kit inspect`, but an author can't write it.
- **`iconUrl`** must be `https`. The spec explains: "a consumer fetches and renders this rather than merely displaying it", and "plain `http:` is refused so a rendered icon is not attacker-swappable in transit" (from the spec).

**`version` is a fallback, never an override.** It supplies the version for unversioned `provides` entries "when the Kit is consumed by a reference that carries no version of its own — a local directory, a git branch or commit. A version-shaped consumption reference (an OCI tag, a version-shaped git ref) always wins over it, so a stale `version:` cannot lie to the resolver; an explicit `provides: [name@version]` outranks both." (from the spec) The motd kit says `provides: ["motd"]` and `version: "1.0.0"`, and a set that includes it lists `motd@1.0.0`, as you'll see.

## What a kit provides and needs

Four fields describe how kits relate to each other. They are separate from `capabilities`, which the sandbox host answers:

```yaml
provides: ["gh@2.98.0"]                         # what this kit offers
requires: ["node >= 20.0.0, < 21.0.0"]          # must be satisfied by the resolved set
integrates: ["docker-engine >= 25.0.0"]          # works with when present
conflicts: ["podman"]                           # must be absent from the resolved set
```

(That example is from the spec.)

- **`provides`** entries are `name` or `name@version`. "Nothing an author offers is provided implicitly" (from the spec). If other kits should be able to require yours, say so here.
- **`requires`** entries are `name`, or `name <op> version`, where `<op>` is `>=`, `>`, `<=`, `<` or `=`. Add more constraints after commas, and all must hold: `node >= 20.0.0, < 21.0.0` means any 20.x.
- **`integrates`** has the same grammar. It means "I work with this if it's there": an absent provider is fine, and a present one must meet the constraint.
- **`conflicts`** entries are bare names that must not be in the set.

**Names.** A bare name like `gh` is short for `com.docker.kit/gh`. Anyone else's names use a reverse-DNS namespace, like `com.example/gh`, which never matches `gh`. Names are lowercase letters and digits with `-`, `.` and `+`. The single-label namespaces `deb/` and `apk/` are reserved for entries publishing derives from a workload's package database. You'll see those in the workload section.

**Versions** are dotted segments, "`[0-9]+(\.[0-9A-Za-z-]+)*` — dotted segments, **no `v` prefix**" (from the spec). Numeric segments compare as numbers, so `1.10.0` is newer than `1.9.0`. "An **unversioned provide satisfies only an unconstrained require**" (from the spec): `requires: ["gojq >= 0.12.0"]` isn't met by a kit that provides a bare `gojq`.

**Resolution is a closed-set check, not a solver.** Kits never fetch what they require. The set you give either satisfies every requirement or it fails. The spec lists what a runtime must refuse, and the frontend refuses the same at build time: a requirement nothing in the set provides, a conflict that is present, an integration that a present provider doesn't meet, anything but exactly one workload, and two kits providing the same name "at any versions". "Composing `claude` with `claude-mixin` is the canonical mistake this refuses — the workload already carries the agent the mixin installs." (from the spec) The kit sets section shows each of these errors.

The frontend checks each entry's shape when it reads the descriptor:

```console runnable
$ docker buildx build -f bad/unversioned/unversioned.yaml bad/unversioned/
…
   4 | >>> provides: ["thing"]
…
ERROR: failed to build: failed to solve: provides entry "thing" has no version: add @<version> here or a top-level version: field (a version-shaped image tag can override it at consumption, but a published kit must carry one)
$ docker buildx build -f bad/vprefix/vprefix.yaml bad/vprefix/
…
   4 | >>> provides: ["thing@v1.0.0"]
…
ERROR: failed to build: failed to solve: provides entry "thing@v1.0.0": invalid version "v1.0.0"
$ docker buildx build -f bad/debns/debns.yaml bad/debns/
…
   4 | >>> provides: ["deb/bash@5.2.37"]
…
ERROR: failed to build: failed to solve: provides entry "deb/bash@5.2.37" is in the deb/ namespace, which publishing fills from the image's package database; drop it and let the build state what the content carries
$ docker buildx build -f badrange/badrange.yaml badrange/
…
   5 | >>> requires: ["gojq >= 2.0.0, < 1.0.0"]
…
ERROR: failed to build: failed to solve: requires entry "gojq >= 2.0.0, < 1.0.0": unsatisfiable constraints: >= 2.0.0 and < 1.0.0
$ docker buildx build -f bad/reqarg/reqarg.yaml bad/reqarg/
…
   7 | >>> requires: ["labtool >= ${{ kit.args.min }}"]
…
ERROR: failed to build: failed to solve: requires entry "labtool >= ${{ kit.args.min }}": arg references are not allowed in requires
```

In order:

1. **A published kit must carry a version**, in the entry or in `version:`.
2. **No `v` prefix.** `v1.0.0` and `1.0.0` would be two spellings of one point.
3. **`deb/` is reserved** for derived entries.
4. **A range no version can meet** is refused when it's read, not at resolution.
5. **Argument references are allowed only in `provides` and `version`.** "`requires`, `integrates`, and `conflicts` MUST stay literal: they are what the resolver judges, and a parameterized constraint would make the judgment depend on caller input." (from the spec)

```quiz
id: provides-versions
question: "A set contains `lint` (which says `provides: [\"lint\"]` and nothing else about versions, published as `acme/lint:latest`) and `ci`, which says `requires: [\"lint >= 1.0.0\"]`. Will the set build?"
options:
  - text: "No: lint has no version, and an unversioned provide satisfies only an unconstrained require"
    correct: true
  - text: "Yes: a missing version counts as the newest"
    why: "The spec rules this out on purpose, so a constraint never silently matches a kit that declared no version."
  - text: "Yes: the resolver downloads a lint that meets the range"
    why: "Resolution is a closed-set check. Nothing is fetched to satisfy a requirement."
  - text: "Yes, because `latest` is read as a version"
    why: "Only a version-shaped tag, like `1.4.0`, can supply a version. `latest` isn't one."
explain: "In practice the frontend refuses to publish `provides: [\"lint\"]` with no version at all, so lint's author has to add `@<version>` or a top-level `version:`."
```

## Arguments

`args` declares named values that someone supplies when building or creating, referenced anywhere in the descriptor as `${{ kit.args.<name> }}`. "The `${{` opener is not valid shell, so the vocabulary can never collide with `$VAR` or `${VAR}`, which pass through untouched for the shell at run time." (from the spec) Each argument can have these fields (from the spec):

| Field | Meaning |
| --- | --- |
| *the key* | The argument's name. Must match `^[A-Za-z_][A-Za-z0-9_]*$` |
| `default` | Used when nothing is supplied. `default: ""` is a real default. Excludes `required` |
| `required` | `true` means a value must be supplied |
| `description` | Shown wherever the kit's inputs are listed |
| `enum` | The exact list of accepted values. Excludes `pattern` |
| `pattern` | An RE2 regular expression matched against the **whole** value. Excludes `enum` |
| `buildArg` | Resolves the argument **at build**. The value is validated, passed to the recipe as `--build-arg <buildArg>=<value>`, and expanded into the published descriptor |
| `env` | Resolves the argument **at create**, and exports it to the container under this name. Excludes `buildArg` |

An argument with neither `buildArg` nor `env` also resolves at create. It only reaches places in the descriptor that reference it, such as a file a lifecycle capability writes. "An arg reaches the running container only via `env:`, and the build only via `buildArg:`" (from the spec). The spec calls this private by default.

### Two phases

labtool has one argument in each phase. Its published descriptor, printed in full in the publishing section below, shows the difference:

- `"provides": ["labtool@1.2.0"]`: the source said `labtool@${{ kit.args.version }}`. `version` has `buildArg`, so it was resolved at build and **expanded** into the published descriptor.
- `"content": "${{ kit.args.mode }}"`: `mode` has no `buildArg`, so the reference stays in the published descriptor. `sbx` resolves it when a sandbox is created, from `--kit-arg` or the default. The spec calls the result "the **effective descriptor**: the document enforcement, the lock, and the permission gate judge", and "the published descriptor is never rewritten" (from the spec).
- `"args"` keeps both declarations, with their `enum` and `pattern`, so `sbx` can validate a `--kit-arg` value before using it.

A build argument is always set through the kit's name. Setting the Dockerfile's name directly doesn't get around the kit's check: the frontend passes its own resolved value, and yours is replaced:

```console runnable
$ docker buildx build -f labtool/labtool.yaml --build-arg LABTOOL_VERSION=nine -t localhost:5000/lab/labtool:raw --push labtool/
…
$ crane manifest --platform $P localhost:5000/lab/labtool:raw | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c .provides
["labtool@1.2.0"]
$ crane export --platform $P localhost:5000/lab/labtool:raw - | tar -xOf - usr/local/bin/labtool | tail -n 1
echo "labtool 1.2.0 mode=$mode"
```

The build succeeded, and both the descriptor and the script say `1.2.0`, the default. `nine` never reached either.

The spec says "a supplied name the Kit never declared" is an error. Frontend 3.0.0-m.6 doesn't enforce that for build arguments: `--build-arg colour=red` on the motd kit, which declares no `colour`, built without complaint, with the default greeting. Don't count on a typo in `--build-arg` being caught.

### Declaration errors

```console runnable
$ docker buildx build -f badkey/badkey.yaml badkey/
badkey.yaml:7
--------------------
   5 |     args:
   6 |       lint-mode:
   7 | >>>     default: check
   8 |     capabilities:
   9 |       - type: com.docker.sandbox/agent-context@1
ERROR: failed to build: failed to solve: args.lint-mode: invalid arg name
$ docker buildx build -f undeclared/undeclared.yaml undeclared/
ERROR: failed to build: failed to solve: descriptor references ${{ kit.args.mode }} but declares no arg "mode"
$ docker buildx build -f bothphases/bothphases.yaml bothphases/
bothphases.yaml:7
--------------------
   6 |       mode:
   7 | >>>     default: check
   8 | >>>     env: LINT_MODE
   9 | >>>     buildArg: LINT_MODE
  10 |     capabilities:
ERROR: failed to build: failed to solve: args.mode: env and buildArg are mutually exclusive; an arg resolves in one phase
```

1. **A hyphen isn't allowed in a name.** Use `lint_mode`.
2. **"Every reference MUST be declared."** The undeclared reference was inside an agent-context `content` string, and the frontend found it there.
3. **One phase per argument.** A value can't be both baked into the image and chosen per sandbox.

### A whole-value reference changes type

Expansion works on the decoded YAML, not on its text. "A value is therefore carried verbatim whatever it contains: quotes and backslashes cannot terminate or re-escape the scalar they land in." (from the spec) And there's one conversion (from the spec):

> When a string is nothing but a reference, the resolved value takes the type its spelling names, so a numeric arg reaches a numeric field (`container: ${{ kit.args.port }}`). Only a spelling that survives a round trip converts: `8080` is an integer and `1.5` a float, while `1.0`, `007`, and `1e5` re-render differently and stay strings … A reference embedded in a larger string, or standing in a map key, is always text.

That is what lets a `port` argument fill `port@1`'s numeric `container` field. It also means a whole-value reference in a **string** field breaks when the value looks like a number. The lab's `devtools` mixin 2.1.0 had a `port` argument, default `"8080"`, used in two places:

```yaml
  - type: com.docker.sandbox/port@1
    config:
      name: devserver
      container: ${{ kit.args.port }}
…
      files:
        - path: /home/agent/.config/devtools/port
          content: "${{ kit.args.port }}"
```

devtools built and published fine: "At build and load, a capability entry whose config references an arg passes leniently" (from the spec). The failure came when a set included it. A set resolves each component's arguments, and `content` became the integer `8080`:

```console runnable
$ docker buildx build -q -f devset/devset.yaml devset 2>&1 | sed -n "/^ERROR/,\$p"
ERROR: failed to build: failed to solve: localhost:5000/lab/devtools:2.1.0: declarations are invalid once its args resolve: capabilities[3]: capability com.docker.sandbox/lifecycle@1: json: cannot unmarshal number into Go struct field Lifecycle.files.0.content of type string
```

The same would happen at sandbox creation, where `sbx` expands the descriptor the same way. The fix is to make the reference part of a larger string, which is always text. devtools 2.1.1 writes `content: "port=${{ kit.args.port }}"`, and the file holds `port=8080`. The `container` field keeps its whole-value reference, because there the integer is what's wanted.

```quiz
id: arg-phases
question: "A mixin declares `model: {default: sonnet, enum: [sonnet, opus]}` and `version: {default: \"2.1.0\", buildArg: TOOL_VERSION}`, and uses both in its descriptor. After `docker buildx build --push`, which references are still `${{ … }}` in the published descriptor?"
options:
  - text: "Only `${{ kit.args.model }}`: `version` resolved at build and was expanded, `model` resolves when a sandbox is created"
    correct: true
  - text: "Neither: the frontend expands every reference with its default"
    why: "Only build-phase arguments are expanded at publish. The published descriptor keeps create-phase references so `sbx` can resolve them per sandbox."
  - text: "Both: all references resolve at sandbox creation"
    why: "`buildArg` makes an argument resolve at build, and the value is baked into the descriptor and the image."
  - text: "Only `${{ kit.args.version }}`, because a `buildArg` value is secret"
    why: "Build arguments aren't secret. They are expanded into the published descriptor for everyone to read."
explain: "`model` has no `buildArg`, so it stays a reference, and `sbx run … --kit-arg model=opus` picks the value at creation."
```

## Capabilities

`capabilities` lists "everything the Kit needs but cannot supply itself: a list of **typed, versioned capability requests**, each answered — granted, refused, or prompted — by the host" (from the spec). The docs put the difference from the Dockerfile plainly: "A kit's Dockerfile defines how its image is built. Its capabilities describe what Docker Sandboxes needs to do when preparing and running the sandbox. … Building or running the image with Docker alone doesn't apply these capability settings." (from the docs)

Each entry has these fields (from the spec):

```yaml
capabilities:
  - type: com.docker.sandbox/credential@1    # REQUIRED: <namespace>/<name>@<version>
    name: GitHub access                      # optional display label
    optional: true                           # default false
    description: GitHub API access           # shown wherever the request is listed
    config:                                  # type-specific payload
      service: github
      phase: runtime
```

- **`type`** is `<namespace>/<name>@<version>`. The `@1` is the version of that capability's config schema. "It is independent of the kit format version and the `sbx` release" (from the docs).
- **`name`** and **`description`** are for people. A name is only a label: "Changing only a name does not widen permissions" (from the spec).
- **`optional: true`** means the kit still works without it. "An unknown or unprovidable optional entry is skipped and recorded; a required one fails resolution closed." (from the spec)
- **`config`** is the type's settings. For well-known types it's decoded strictly, so an unknown key is an error.

labtool asks for four things:

1. **`network-policy@1`**: while the agent runs, allow `api.example.com` on port 443.
2. **`credential@1`**, optional: a key the host stores under the service name `labapi`. The container gets `LAB_API_KEY` holding a placeholder, and the proxy adds `Authorization: Bearer <key>` to requests for `api.example.com`.
3. **`lifecycle@1`**: before the agent starts, write the `mode` argument's value to `/home/agent/.config/labtool/mode`, which the labtool script reads.
4. **`agent-context@1`**: add `labtool-context.md` to the agent's instructions.

### The well-known types

| Type | Asks the host for | Shape | Widens permissions |
| --- | --- | --- | --- |
| `network-policy@1` | Allowed and denied hosts, for the install phase and at run time | One per kit | Yes |
| `network-policy@2` | The same, with entries that can limit HTTP methods and paths | One per kit, and never beside `@1` | Yes |
| `credential@1` | A stored secret, by service name, for one phase | One per (service, phase) | Yes |
| `volume@1` | Persistent or tmpfs storage at a path | One per path | Yes |
| `port@1` | A container port published to the host | One per (container port, transport) | Yes |
| `usb-device@1` | A USB device passed through | One per device | Yes |
| `resources@1` | CPU, memory and GPU for the sandbox | One per kit | No |
| `privileged@1` | Elevated privilege. No config | One per kit | Yes, "the strongest single widening" |
| `long-running@1` | Keep running with no client attached. No config | One per kit | No |
| `lifecycle@1` | Commands and files at creation and start | One per kit | No |
| `agent-context@1` | Instructions for the agent | One per kit | No |
| `agent-sessions@1` | The argv the host uses to prompt, list, resume or continue the agent's sessions | One per kit | No |
| `agent-skills@1` | The host's shared skills store, mounted at a path | One per path | Yes |
| `kit-registry@1` | The runtime's own kit registry. No config | One per kit | Yes |
| `sbx@1` | Launch the workload the platform's way. No config | One per kit | No |

All the types are in the `com.docker.sandbox/` namespace, shortened here. "Shape" is the spec's arity rule. "Policy-shaped types are singletons" (from the spec), and a second entry is an error:

```console runnable
$ docker buildx build -f bad/twonet/twonet.yaml bad/twonet/
twonet.yaml:9
--------------------
   7 |           runtime:
   8 |             allow: [a.example.com]
   9 | >>>   - type: com.docker.sandbox/network-policy@1
  10 |         config:
  11 |           runtime:
--------------------
ERROR: failed to build: failed to solve: capabilities[1]: com.docker.sandbox/network-policy@1 already declared at capabilities[0]
$ docker buildx build -f net12/net12.yaml net12/
net12.yaml:8
--------------------
   6 |       - type: com.docker.sandbox/network-policy@1
   7 |         config: {runtime: {allow: [a.example.com]}}
   8 | >>>   - type: com.docker.sandbox/network-policy@2
   9 |         config: {runtime: {allow: [b.example.com]}}
  10 |     
ERROR: failed to build: failed to solve: capabilities[1]: com.docker.sandbox/network-policy@2 cannot be declared beside com.docker.sandbox/network-policy@1 at capabilities[0]; a descriptor states one network-policy version
```

Put all your hosts in one entry. Instance-shaped types, like `credential@1` and `volume@1`, appear once per thing, and exact duplicates are rejected.

"Widens permissions" is the spec's **permission surface**: the normalized list of everything the host must grant. A host that gates kit updates records a kit's surface, and an update that widens it "MUST stop for approval" (from the spec). Widening includes "a new allow entry, a **removed deny entry** (the deny was part of what made the grant acceptable), a new credential, path, port, USB match, privileged" (from the spec). The others grant nothing: "`resources@1`, `lifecycle@1`, `agent-context@1`, `agent-sessions@1`, and `sbx@1` contribute nothing to the surface: resource limits constrain the Kit rather than grant it anything, the next three run inside the sandbox on the entrypoint's trust plane" (from the spec). An install hook runs as root inside the sandbox, but it's still inside the sandbox.

**Not every runtime supports every type.** "`sbx` doesn't apply `usb-device@1`, `privileged@1`, or `agent-sessions@1` requests. Its capability enforcement can let sandbox creation succeed even when a required capability is unsupported. Don't rely on this behavior: choose capabilities supported by the runtime where your kit will run. The `kit-registry@1` capability is restricted to approved OCI builder kits; local and Git kit sources don't receive it." (from the docs)

**Unknown types** are the extension point. The frontend checks the type's grammar and arity, and carries the config through untouched:

```yaml
capabilities:
  - type: com.example/telemetry@1
    optional: true
    config: {endpoint: https://telemetry.example.com}
```

```console runnable
$ docker buildx build -q -f unknowncap/unknowncap.yaml -t localhost:5000/lab/unknowncap:1.0.0 --push unknowncap >/dev/null && crane manifest --platform $P localhost:5000/lab/unknowncap:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.capabilities\"]"
com.example/telemetry@1
```

It built and was published. What happens next is the host's decision: "a host that does not recognize a **required** type MUST refuse the Kit by that type's name; an **optional** unknown type MUST be skipped and recorded" (from the spec). This one is optional, so a host that doesn't know it skips it.

### network-policy@1

```yaml
- type: com.docker.sandbox/network-policy@1
  config:
    install:
      allow: ["*"]
    runtime:
      allow: [api.example.com:443, "*.pypi.org"]
      deny: [telemetry.example.com]
```

- **`install`** rules apply only while install hooks run. They're "open while the composition's lifecycle install hooks run, and **closed before the workload's entrypoint starts**. Install-phase grants are unreachable from the running agent." (from the spec) A kit that downloads during setup can have wide install rules without giving the agent that access.
- **`runtime`** rules apply while the agent runs.
- Each has **`allow`** and **`deny`**. Anything not allowed is refused, and deny wins over allow.

Patterns (from the spec):

| Pattern | Example | Matches |
| --- | --- | --- |
| Exact host | `api.example.com` | That host, any port |
| Host and port | `api.example.com:443` | That host on that port |
| One-label wildcard | `*.example.com` | Exactly one subdomain label: `a.example.com`, not `a.b.example.com` |
| Everything | `*` or `**` | All egress, "typical only for install phases of build-heavy Kits" |

Quote patterns that start with `*`: in YAML a leading `*` starts an alias. Enforcement happens "at a boundary the sandbox cannot bypass (typically a host-side proxy the container's egress is forced through)" (from the spec). For sbx, that's the proxy you met in the configuration lesson, and its log is `sbx policy log`. Kit rules sit inside the sandbox's policy, not above it: "Kit allow rules can't grant access beyond your organization's policy." (from the docs)

### network-policy@2

Version 2 keeps @1's host strings and adds **bounded** entries that name the hosts, the HTTP methods and the paths:

```yaml
- type: com.docker.sandbox/network-policy@2
  config:
    install:
      allow: [registry.npmjs.org]
    runtime:
      allow:
        - hosts: [api.github.com]
          methods: [GET, HEAD]
          paths: [/repos/**]
      deny: [telemetry.example.com]
```

That's from the lab's devtools mixin. It lets the agent read repositories through the GitHub API, and nothing else on that host: "An entry stating neither `methods` nor `paths` is **unbounded**: it grants the connection, for any protocol, exactly as `@1` did. An entry stating either is **bounded**: it grants matching HTTP requests and nothing else, so the same host carries no other traffic through that entry." (from the spec)

The rules are strict so an entry can't look narrower than it is:

- **Paths need methods.** "A path entry that did not say which methods it bounds would read as a restriction while granting every verb on that path" (from the spec). Write `methods: [ANY]` when you mean every method:

```console runnable
$ docker buildx build -f pathsnomethods/pathsnomethods.yaml pathsnomethods/
pathsnomethods.yaml:11
--------------------
   9 |             allow:
  10 |               - hosts: [api.example.com]
  11 | >>>             paths: [/v1/**]
  12 |     
ERROR: failed to build: failed to solve: capabilities[0]: runtime entry states paths without methods; name the methods the paths bound, or methods: [ANY] for every method
```

- **Methods are uppercase.** `get` is an error, not quietly fixed.
- **An empty `methods` or `paths` list is an error.** Only a missing field means "all".
- **A bounded allow entry names its hosts literally**, with no `*`.

### credential@1

A credential request names a secret by the service it's stored under on the host, and says how it reaches the requests that need it:

| Field | Meaning |
| --- | --- |
| `service` | Required. The name in the host's credential store, lowercase with hyphens, such as `anthropic` or `github` |
| `phase` | Required. `install` or `runtime` |
| `apiKey.name` | The environment variable inside the sandbox |
| `apiKey.proxyManaged` | "The real value stays on the host" (from the spec). The variable holds a placeholder |
| `apiKey.inject[]` | Rewrite rules: `domain`, then `header` and `format`, such as `Authorization` and `"Bearer %s"`, or `scheme: basic` with a `username` |
| `oauth.*` | OAuth flows: the token endpoint to intercept, the placeholder tokens, a credential file to render, and more |

The tool-mixin tutorial's Anthropic credential is the typical shape (from the docs):

```yaml
  - type: com.docker.sandbox/credential@1
    config:
      service: anthropic
      phase: runtime
      apiKey:
        name: ANTHROPIC_API_KEY
        proxyManaged: true
        inject:
          - domain: api.anthropic.com
            header: x-api-key
            format: "%s"
```

"Inside the sandbox, `ANTHROPIC_API_KEY` contains a placeholder. The host proxy inserts the real key into the `x-api-key` header when Claude Code calls the API." (from the docs) The user stores the key with `sbx secret set anthropic` and approves the kit's request to use it.

A credential doesn't open the network: "Network access and credential access are separate: declaring a credential doesn't allow connections to its service." (from the docs) The frontend enforces the pairing. Every inject `domain` must be in the same phase's allow list. This mixin injects into `status.example.com` and has no network policy:

```console runnable
$ docker buildx build -q -f status/status.yaml -t localhost:5000/lab/status:1.0.0 --push status 2>&1 | tail -n 9
status.yaml:16
--------------------
  14 |             proxyManaged: true
  15 |             inject:
  16 | >>>           - {domain: status.example.com, header: Authorization, format: "Bearer %s"}
  17 |     build: |
  18 |       FROM scratch
--------------------
ERROR: failed to build: failed to solve: capabilities[0] (status): inject domain "status.example.com" is not in the network policy's runtime allow list
```

`(status)` is the credential's service name. After adding `network-policy@1` with `runtime: {allow: ["status.example.com:443"]}`, it built:

```console runnable
$ docker buildx build -q -f status/status.yaml -t localhost:5000/lab/status:1.0.0 --push status
sha256:dad529884d4bd970d9935e0484262868147f66b265082c1e77c6485d85967fa5
$ crane manifest --platform $P localhost:5000/lab/status:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.capabilities\"]"
com.docker.sandbox/credential@1,com.docker.sandbox/network-policy@1
$ crane manifest --platform $P localhost:5000/lab/status:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c ".capabilities[1] | {optional, service: .config.service}"
{"optional":null,"service":"status"}
```

`optional` is `null`, not set, so this credential is **required**. "MUST fail resolution when a **required** entry has no binding" (from the spec): a sandbox with this kit isn't created until the user stores and approves a `status` credential. labtool marks its credential `optional: true`, so labtool still works without a key.

An `install` credential lasts only as long as the install phase: "an `install` credential is injectable only while" install hooks run (from the spec), exactly like install-phase network rules.

### lifecycle@1

Lifecycle is how a kit runs commands and writes files in the sandbox it lands in:

| Field | Meaning |
| --- | --- |
| `install[]` | Commands run **once**, when the sandbox is created, before the agent starts. Each has `command`, and optionally `user`, `env` and `description` |
| `startup[]` | Commands run **every time** the sandbox starts. Each has `command`, and optionally `user`, `background` and `env` |
| `files[]` | Files written before the agent starts: `path` (absolute), `content`, and optionally `mode` (octal) and `overwrite` (default `true`) |
| `interactive` | Arguments added to the workload's command for an interactive session |

A `command` is a string, run with `sh -c`, or a list, run directly. The devtools mixin uses all three kinds:

```yaml
  - type: com.docker.sandbox/lifecycle@1
    config:
      install:
        - command: chown 1000:1000 /home/agent/.cache/devtools
          user: "0"
          description: Hand the fresh volume to the agent
      startup:
        - command: [sh, -c, "devserver --port ${{ kit.args.port }} >/tmp/devserver.log 2>&1"]
          background: true
      files:
        - path: /home/agent/.config/devtools/port
          content: "port=${{ kit.args.port }}"
          mode: "0600"
          overwrite: false
```

- The **install hook** runs as `user: "0"`, root, to give the agent a volume that was mounted owned by root. Without `user`, install hooks default to root anyway, and startup hooks and files to the agent, uid 1000 (from the spec). Writing `"0"` states it.
- The **startup hook** runs the dev server in the background every boot. "Hook authors MUST make `startup` hooks idempotent: every boot means every boot." (from the spec)
- The **file** holds the port and is readable only by its owner, the agent. With `overwrite: false`, a file that already exists, perhaps one the user edited, is kept.

When each piece runs, in `sbx` (from the docs):

| Where to put the work | When it runs in `sbx` | Example |
| --- | --- | --- |
| Dockerfile `RUN` and `COPY` | Image build | Install a tool and copy its default configuration |
| Lifecycle `install` hooks | Once during sandbox creation, before the agent launches | Register a CA or populate a mounted directory |
| Lifecycle `files` | During creation, after install hooks and before the agent launches | Generate settings from kit arguments |
| Lifecycle `startup` hooks | Every sandbox start, alongside the agent | Start a background service or refresh state after a restart |

"In `sbx`, they run alongside the agent, so the agent might start before they finish. If a command must finish before every agent launch, put it in the workload's entrypoint instead." (from the docs)

Hooks from different kits run "in **dependency order** (a provider's hooks before its requirers')" (from the spec). That's how a mixin can use a tool from the workload. Docker's internal-CA pattern copies a certificate in its layer, then registers it with the workload's `update-ca-certificates` (from the docs):

```yaml
build: |
  FROM scratch
  COPY internal-ca.crt /usr/local/share/ca-certificates/team-internal-ca.crt

capabilities:
  - type: com.docker.sandbox/lifecycle@1
    config:
      install:
        - command: update-ca-certificates
          user: "0"
```

**A hook's environment is filtered.** The spec's rule: a hook sees only the variables it names in `env`, plus a baseline of `PATH`, `HOME`, `HOSTNAME`, `TERM`, `PWD`, `OLDPWD`, `SHLVL` and `_`, taken from the image and sandbox, never the host. `sbx` is a little different: "install hooks receive a limited set of environment variables: basic process variables, proxy settings, and certificate paths. If your command needs another variable, name it in the hook's `env` list. For example, `env: [WORKSPACE_DIR]` gives the command the mounted workspace's path. In `sbx`, startup hooks receive the sandbox's environment without this filtering." (from the docs)

`${{ kit.args.* }}` in commands and file contents expands at creation. `$VAR` is left alone for the shell.

Two errors guard the shape:

```console runnable
$ docker buildx build -f bad/emptylc/emptylc.yaml bad/emptylc/
emptylc.yaml:6
--------------------
   4 |     capabilities:
   5 |       - type: com.docker.sandbox/lifecycle@1
   6 | >>>     config: {}
   7 |     
--------------------
ERROR: failed to build: failed to solve: capabilities[0]: lifecycle declares no hooks, no files, and no interactive tail; drop the entry instead
$ docker buildx build -f bad/relfile/relfile.yaml bad/relfile/
relfile.yaml:8
--------------------
   6 |         config:
   7 |           files:
   8 | >>>         - path: ~/.config/x.json
   9 |               content: "{}"
  10 |     
--------------------
ERROR: failed to build: failed to solve: capabilities[0]: files[0]: path "~/.config/x.json" must be absolute
```

`~` is a shell shortcut, and there's no shell here. Write `/home/agent/.config/x.json`.

### agent-context@1

Instructions for the agent, in one of two forms:

| Field | Meaning |
| --- | --- |
| `filename` | The instruction file the agent reads, such as `CLAUDE.md` or `AGENTS.md`. **Workload kits only** |
| `contentFile` | A file in the kit's directory. The frontend stages it at `/usr/share/sandbox/kit/<stem>/` and "**rewrites this field to the staged in-image path**" (from the spec). Excludes `content` |
| `content` | The text inline. Excludes `contentFile` |

labtool wrote `contentFile: ./labtool-context.md`. The published descriptor says `"contentFile": "/usr/share/sandbox/kit/labtool/labtool-context.md"`, and the file is in the image.

The instruction file belongs to whoever owns the environment, so a mixin can't name one:

```console runnable
$ docker buildx build -f bad/mixinfile/mixinfile.yaml bad/mixinfile/
mixinfile.yaml:7
--------------------
   5 |       - type: com.docker.sandbox/agent-context@1
   6 |         config:
   7 | >>>       filename: AGENTS.md
   8 |           content: hi
   9 |     
--------------------
ERROR: failed to build: failed to solve: capabilities[0]: agent-context filename is workload-kit-only: the profile belongs to the kit that owns the environment; a mixin contributes contentFile or content
```

At run time, the workload's file is written beside the workspace, and each kit's text is linked from it: "the profile carries a per-kit index (a "Kits" section) telling the agent which Kit contributed what and where to read it on demand — stacking mixins does not bloat the always-loaded profile" (from the spec).

### volume@1, port@1 and resources@1

```yaml
  - type: com.docker.sandbox/volume@1
    config:
      path: /home/agent/.cache/devtools
      size: ${{ kit.args.cache_size }}
  - type: com.docker.sandbox/port@1
    config:
      name: devserver
      container: ${{ kit.args.port }}
```

- **`volume@1`** mounts storage at `path` "before lifecycle hooks run" (from the spec), so install hooks can prepare it. `size` is a byte size like `512m` or `2g`. `tmpfs: true` makes it RAM-backed and lost on stop. `mode` sets permissions. In `sbx`: "If you omit `size`, `sbx` allocates `512m`", "The volume capability's `mode` setting applies only to tmpfs mounts", and "A replacement sandbox gets its own volume" (from the docs). A mount hides whatever the image had at that path, so Docker's tool-state pattern keeps defaults elsewhere in the image and copies them in from an install hook, only when the file isn't there yet.
- **`port@1`** publishes a container port. `container` is 1 to 65535, and `transport` is `tcp` (the default) or `udp`. The kit never picks the host port: the runtime "MUST allocate the host side itself — a Kit cannot pin a host port (two Kits requesting the same one would collide)" (from the spec).
- **`resources@1`** sets `cpu`, `memory` and `gpu`. labshell asks for `cpu: 2` and `memory: 4g`. In `sbx`: "Use a whole number of CPU cores. Anyone running the kit can override these defaults with `--cpus` and `--memory` when creating a sandbox." And "`sbx` ignores resource settings on mixins added separately, and it doesn't use the capability's `gpu` field to select GPUs." (from the docs)

devtools declares `cache_size` and `port` without `buildArg`, so they're create-phase arguments, and the references stay in the published descriptor:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/devtools:2.1.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq "{provides, requires, integrates, conflicts, port: (.capabilities[] | select(.type|test(\"port\")) | .config), volume: (.capabilities[] | select(.type|test(\"volume\")) | .config)}"
{
  "provides": [
    "devtools"
  ],
  "requires": [
    "mini >= 1.0.0, < 2.0.0"
  ],
  "integrates": [
    "lint >= 1.0.0"
  ],
  "conflicts": [
    "podman"
  ],
  "port": {
    "container": "${{ kit.args.port }}",
    "name": "devserver"
  },
  "volume": {
    "path": "/home/agent/.cache/devtools",
    "size": "${{ kit.args.cache_size }}"
  }
}
```

`container` is still the string `"${{ kit.args.port }}"` in the published descriptor. It becomes the integer `8080` only when resolved, which is the type rule from the arguments section at work. Also note `provides: ["devtools"]` with no version in the entry: the descriptor's top-level `version: "2.1.0"` supplies it when the kit is consumed.

### The rest

- **`sbx@1`** has no config. A workload declares it to ask for the sbx platform's launch contract. The workloads section covers what it requires.
- **`long-running@1`** has no config. The sandbox keeps running when the last client disconnects: "A background startup hook or a published port alone does not request this behavior" (from the spec).
- **`privileged@1`** has no config, and "any `config` value is a validation error" (from the spec). Its `description` should say why. `sbx` doesn't apply it.
- **`agent-skills@1`** mounts the host's shared skills store at `path`, with `mode: readonly` (the default) or `readwrite`. The kit's mode is "the most access the Kit is willing to take, not a demand" (from the spec): the host's setting can lower it, never raise it.
- **`agent-sessions@1`** gives a host the argv to run a prompt (`prompt`, which must use `{{.Prompt}}`), `resume` (with `{{.SessionID}}`), `continue`, and a `list` command. `sbx` doesn't apply it.
- **`usb-device@1`** passes a USB device through, matched by `vendorId` and `productId`, or by `class`. `sbx` doesn't apply it.
- **`kit-registry@1`** has no config. It gives access to the runtime's own kit registry, for builder kits Docker has approved.

```quiz
id: kit-credential-network
question: "A mixin declares a runtime `credential@1` for service `acme` that injects into `api.acme.dev`, and a `network-policy@1` that allows `api.acme.dev:443` only in `install`. What happens?"
options:
  - text: "The build fails: an inject domain must be in the allow list of the same phase as the credential"
    correct: true
  - text: "It builds, and the proxy injects the key during install only"
    why: "The frontend checks this at build. The credential's phase is runtime, and the runtime allow list doesn't have the domain."
  - text: "It builds, and sbx widens the runtime allow list to match the credential"
    why: "Nothing adds network rules for you. Declaring a credential doesn't allow connections to its service."
  - text: "It builds, but the credential is skipped because it isn't optional"
    why: "Required or optional doesn't matter here. The build refuses the pairing."
explain: "Move `api.acme.dev:443` to `runtime.allow`, or make the credential `phase: install` if it's only needed by install hooks."
```


## Workloads

A workload is the kit whose layers become the sandbox's root filesystem and whose image config says how the agent starts. A composition has exactly one. Everything else is a mixin laid on top of it.

### What a workload has to provide

The docs list four base image requirements (from the docs):

- "Tools: Include `curl`, `git`, and trusted CA certificates for accessing source repositories and making HTTPS requests."
- "Shells: Provide executable `/bin/sh` and `/bin/bash` files for setup commands and agent launch."
- "User account: Create a non-root `agent` account with UID 1000 and home directory `/home/agent`. Add the account to `/etc/passwd` and set `USER agent` in the image."
- "Launch command: Set `ENTRYPOINT` or `CMD` to the agent or shell you want the sandbox to launch."

The spec calls this the **platform floor**: "Kit content (recipes, lifecycle hooks, staged files) MAY assume the platform floor of a conforming runtime: `bash` and `sh`, `curl`, `git`, a populated CA store, and a non-root default user named `agent`, uid `1000`, home `/home/agent`. Everything else a Kit needs, it installs or ships." (from the spec) That's why a mixin's install hook can call `curl` or `git` without shipping them: the workload promised them.

Two more details from the docs. `sbx` reads the user from the image, not from a fixed rule: "Docker Sandboxes uses the account's entry in `/etc/passwd` to determine the user ID, group ID, and home directory when running commands and writing files." And the working directory: "For a sandbox with a mounted workspace, `WORKDIR` doesn't choose the mount location. For a sandbox without a mounted workspace, `sbx` uses the image's absolute `WORKDIR` as the working directory. If the image doesn't specify a usable absolute path, `sbx` falls back to `/home/agent/workspace`." (from the docs)

The spec states the floor as a SHOULD, because the frontend can't know which runtime you'll use: "A workload's recipe **SHOULD** build on a base providing the runtime's platform floor … or the Kit builds fine and fails at agent launch." (from the spec) A workload that declares `sbx@1` turns that SHOULD into a check the build runs.

### sbx@1, the launch contract

"`sbx` keeps the sandbox running and starts the agent as a separate process, using the image's launch command. The `com.docker.sandbox/sbx@1` capability declares that your workload is prepared to run this way … This capability takes no `config` and doesn't request extra permissions. It lets the upstream conformance tests check that your image meets the shell and user account requirements before you publish." (from the docs)

The spec page for `sbx@1` says what the declaration promises in each direction. A workload that declares it (from the spec):

| Rule | Check name | Why |
| --- | --- | --- |
| **MUST** ship a POSIX shell at `/bin/sh` the declared user can execute | `posix-shell-present` | "The host runs hooks, install steps, and its own idle process through it." |
| **MUST** ship `bash` at `/bin/bash` the declared user can execute | `bash-present` | "The agent is launched under bash specifically, because bash is what sources `BASH_ENV`" |
| **MUST** declare a non-empty `user` in its image config | `image-declares-user` | "An image that declares none leaves the host nothing to honor" |
| **MUST** resolve that user in `/etc/passwd` to a uid, a gid and a home | `user-resolves-in-passwd` | The host reads the uid "before the container exists", the name to run login commands, the gid "to own what it writes", and the home |
| **SHOULD** name a shipped file by absolute path in `BASH_ENV` | `bash-env-names-a-shipped-file` | "Without it the agent starts with whatever the image config carries and nothing the sandbox adds later" |

The shells are judged without running anything: "what the two shells are held to before publication is presence, kind, and permission for the declared user — an ordinary file at the path with an execute bit that identity can use" (from the spec). A FIFO or a device node at `/bin/sh` fails. A symlink counts when it resolves to an ordinary executable file.

In return, a runtime that accepts `sbx@1` (from the spec):

- "**MUST NOT** let the image's entrypoint become PID 1." The entrypoint names the agent's launch command, which the host runs later.
- "**MUST** run the agent, hooks, and file writes as the user the image config declares".
- "**MUST** launch the agent under `bash` so the file named by `BASH_ENV` is sourced. The agent is not started from a login or interactive shell, so profile and rc files never run; this is the only thing that loads it."
- "**MUST** place the workspace at the image config's working directory when the image declares an absolute one". (The `sbx` docs quoted above say that, with a mounted workspace, `WORKDIR` doesn't choose the mount location. The spec and the docs disagree here. Trust what your `sbx` version does, and keep `WORKDIR` absolute either way.)
- "**MAY** refuse the type."

`BASH_ENV` is a Bash feature you can see without any sandbox. A non-interactive `bash` (one running a script or `-c`) reads the file named by `BASH_ENV` before it runs anything. A login shell reads `/etc/profile` and `~/.profile` instead, and an interactive shell reads `~/.bashrc`. The docs put it this way: "The host launches the agent through non-interactive Bash. To load persistent environment settings at launch, set `BASH_ENV` to an absolute path and include that file in the image. Bash reads this file instead of login profiles or `.bashrc`." (from the docs) `/etc/sandbox-persistent.sh` is the name Docker's images use. The agent appends `export` lines to it, and every later command it runs sees them.

The frontend checks the floor when it builds a workload that declares `sbx@1`. This descriptor builds from bare Alpine:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: workload
version: "1.0.0"
capabilities:
  - type: com.docker.sandbox/sbx@1
build: |
  FROM alpine:3.22
  ENTRYPOINT ["sh"]
```

```console runnable
$ docker buildx build -f floor/floor.yaml -t localhost:5000/lab/floor:1.0.0 --push floor/
…
#8 [1/1] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#9 [kit] stage sources /usr/share/sandbox/kit/floor
floor.yaml:1
--------------------
   1 | >>> # syntax=docker/sandbox-kit:3
   2 |     schemaVersion: "3"
   3 |     kind: workload
--------------------
ERROR: failed to build: failed to solve: conformance:
  - sbx-platform-floor (sbx@1): image config declares no user; declaring sbx@1 asks the host to honor an identity the image does not state
  - sbx-platform-floor (sbx@1): /bin/bash is missing; the host runs hooks through sh and launches the agent under bash
```

The image built (step `#8` ran), and then the frontend refused to publish it. It lists every failure at once, under the check name `sbx-platform-floor`. Alpine has `/bin/sh` (BusyBox), so that rule passed. It has no `bash` and no `USER`, so two rules failed. The error points at line 1 because the problem is the whole image, not one field.

`sbx@1` belongs on a workload only. The spec explains: "the kit whose layers are the root filesystem is the one whose image config carries the identity. A mixin declaring it says nothing a host can act on, because a mixin's image config does not become the composed image's." (from the spec) A mixin that declares it, here with a `config` as well, fails at load:

```console runnable
$ docker buildx build -f bad/sbxcfg/sbxcfg.yaml bad/sbxcfg/
…
sbxcfg.yaml:5
--------------------
   4 |     capabilities:
   5 | >>>   - type: com.docker.sandbox/sbx@1
   6 | >>>     config: {user: agent}
   7 |     
--------------------
ERROR: failed to build: failed to solve: com.docker.sandbox/sbx@1 is workload-only: a mixin's image config never becomes the composed image's, so the identity it would promise is not the one a host reads
```

The `config: {user: agent}` would fail on its own too: `sbx@1` is config-less, "any `config` value is a validation error" (from the spec), and the identity comes from the image's `USER`, because "restating it here would create two answers to one question, and one of them would go stale" (from the spec).

### The lab's workload: labshell

labshell is a plain Debian shell that meets the floor. Its recipe, `labshell/labshell.dockerfile`:

```dockerfile
FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/*
RUN groupadd --gid 1000 agent \
    && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash agent \
    && mkdir -p /home/agent/workspace && chown -R agent:agent /home/agent \
    && touch /etc/sandbox-persistent.sh && chown agent:agent /etc/sandbox-persistent.sh
ENV BASH_ENV=/etc/sandbox-persistent.sh
USER agent
WORKDIR /home/agent/workspace
ENTRYPOINT ["bash"]
CMD ["-l"]
```

Line by line:

- **`FROM debian:trixie-slim`** has `/bin/sh` (dash) and `/bin/bash` already. It has no `curl`, `git` or CA certificates.
- **The first `RUN`** installs the floor's tools. `--no-install-recommends` keeps apt from pulling in suggested extras, and `rm -rf /var/lib/apt/lists/*` drops the package index from the layer.
- **The second `RUN`** creates group and user `agent` with uid and gid 1000, a home at `/home/agent`, and `/bin/bash` as the login shell (that's what goes in `/etc/passwd`). It then creates the workspace directory and hands the whole home to the agent. `touch` creates the empty persistent-environment file, owned by `agent` so the agent can append to it.
- **`ENV BASH_ENV=…`** names that file by absolute path. That's the SHOULD from the table.
- **`USER agent`** is the identity `sbx@1` makes the host honor.
- **`WORKDIR`** is absolute.
- **`ENTRYPOINT ["bash"]` and `CMD ["-l"]`** make the launch command `bash -l`. For a shell workload the shell is the agent. For an agent image, `ENTRYPOINT` would name the agent. The recipes say how to split the two: "`ENTRYPOINT` plus `CMD` is the headless argv. Use `CMD` only for default *arguments* to the entrypoint's binary; a `CMD` that repeats the binary appends a stray argument. An interactive argv tail has no image-config slot and goes in `lifecycle@1`'s `interactive:` field." (from the recipes)

And its descriptor, `labshell/labshell.yaml`:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: workload
displayName: Lab shell
description: A plain Debian shell workload for the course
version: "1.0.0"
provides: ["labshell"]

capabilities:
  - type: com.docker.sandbox/sbx@1
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
        allow: [deb.debian.org]
  - type: com.docker.sandbox/resources@1
    config:
      cpu: 2
      memory: 4g
  - type: com.docker.sandbox/agent-context@1
    config:
      filename: AGENTS.md
      content: |
        A plain Debian shell. Install tools with apt as root.
```

`sbx@1` asks for the launch contract. The network rule lets the agent reach Debian's mirror at runtime (the build's own `apt-get` used the builder's network and needs no rule). `resources@1` asks for 2 CPUs and 4 GB. `agent-context@1` names the profile file `AGENTS.md`, and only a workload may set `filename`. The build runs the recipe, apt output and all:

```console runnable
$ docker buildx build -f labshell/labshell.yaml -t localhost:5000/lab/labshell:1.0.0 --push labshell/
…
#9 21.44 Setting up git (1:2.47.3-0+deb13u1) ...
#9 21.45 Setting up curl (8.14.1-2+deb13u5) ...
#9 21.46 Processing triggers for libc-bin (2.41-12+deb13u4) ...
#9 21.60 Processing triggers for ca-certificates (20250419) ...
#9 21.61 Updating certificates in /etc/ssl/certs...
#9 22.35 0 added, 0 removed; done.
…
```

The runtime contract ends up in the image config, not the descriptor. "The runtime contract lives in the image config, not the descriptor." (from the recipes)

```console runnable
$ crane config --platform $P localhost:5000/lab/labshell:1.0.0 | jq .config
{
  "User": "agent",
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "BASH_ENV=/etc/sandbox-persistent.sh"
  ],
  "Entrypoint": [
    "bash"
  ],
  "Cmd": [
    "-l"
  ],
  "WorkingDir": "/home/agent/workspace",
  "ArgsEscaped": true
}
```

Every field came from the recipe. `PATH` is Debian's own. `ArgsEscaped` is the Windows-only field from the Windows containers module. The Dockerfile frontend wrote it here too, and a Linux runtime ignores it.

A workload is an ordinary image, so plain `docker run` starts it. The spec calls this "Degradation, never breakage": "it runs under a bare `docker run`, minus everything the descriptor declares (no confinement, no credentials, no hooks)" (from the spec).

```console runnable
$ docker run --rm localhost:5000/lab/labshell:1.0.0 -c "id; pwd; echo BASH_ENV=\$BASH_ENV; ls /usr/share/sandbox/kit/labshell"
uid=1000(agent) gid=1000(agent) groups=1000(agent)
/home/agent/workspace
BASH_ENV=/etc/sandbox-persistent.sh
kit.dockerfile
kit.yaml
```

The arguments after the image name replace `CMD`, so this ran `bash -c "…"` as `agent` in the workspace. `docker run` ignored the network rule, the resources and `AGENTS.md`, because only a sandbox runtime reads the descriptor. The staged sources are in `/usr/share/sandbox/kit/labshell`, as for every kit.

The published descriptor has the four capabilities in the order you wrote them:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labshell:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq "del(.provides)"
{
  "schemaVersion": "3",
  "displayName": "Lab shell",
  "description": "A plain Debian shell workload for the course",
  "version": "1.0.0",
  "kind": "workload",
  "capabilities": [
    {
      "type": "com.docker.sandbox/sbx@1"
    },
    {
      "type": "com.docker.sandbox/network-policy@1",
      "config": {
        "runtime": {
          "allow": [
            "deb.debian.org"
          ]
        }
      }
    },
    {
      "type": "com.docker.sandbox/resources@1",
      "config": {
        "cpu": 2,
        "memory": "4g"
      }
    },
    {
      "type": "com.docker.sandbox/agent-context@1",
      "config": {
        "content": "A plain Debian shell. Install tools with apt as root.\n",
        "filename": "AGENTS.md"
      }
    }
  ]
}
```

`del(.provides)` hid one field, because it's long. The next section is about it.

### Derived provides

labshell's source says `provides: ["labshell"]`. Its published descriptor says much more:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labshell:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -r ".provides | length"
115
$ crane manifest --platform $P localhost:5000/lab/labshell:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -r ".provides[]" | grep -v "^deb/"
labshell
```

One entry is yours and 114 start with `deb/`. The frontend read Debian's package database out of the image and published one entry per installed package. The spec explains why: "a base image ships hundreds of packages at versions its author never saw, and `provides: [bash]` under `version: "1.0.0"` publishes `bash@1.0.0` — a statement about the Kit's release number wearing the name of a shell. What `bash` is at is a fact, and the filesystem already records it." (from the spec)

| Namespace | Database it reads (from the spec) |
| --- | --- |
| `deb/` | `/var/lib/dpkg/status` |
| `apk/` | `/lib/apk/db/installed` |

A mixin can then state `requires: ["deb/git >= 2.40"]`, and resolution checks it against the workload's real git.

The versions are not what dpkg prints. Here are eight entries next to the image's own database:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labshell:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -r ".provides[]" | grep -E "^deb/(bash|git|curl|ca-certificates|libc6|tzdata|base-files|perl-base)@"
deb/base-files@13.8
deb/bash@5.2.37
deb/ca-certificates@20250419
deb/curl@8.14.1
deb/git@2.47.3
deb/libc6@2.41
deb/perl-base@5.40.1
deb/tzdata@2026
$ docker run --rm --entrypoint dpkg-query localhost:5000/lab/labshell:1.0.0 -W bash git curl libc6 tzdata base-files perl-base ca-certificates
base-files	13.8+deb13u7
bash	5.2.37-2+b10
ca-certificates	20250419
curl	8.14.1-2+deb13u5
git	1:2.47.3-0+deb13u1
libc6:arm64	2.41-12+deb13u4
perl-base	5.40.1-6+deb13u1
tzdata	2026c-0+deb13u1
```

`--entrypoint dpkg-query` replaced `bash`, and `-W` lists each named package with its version. The rule that maps one column to the other: "The version is the leading dotted-numeric core of what the database records, at most three parts, and **MUST NOT** carry what the distribution wrapped around it: an epoch, a Debian revision, a binNMU, a backport suffix, an apk release. `1:2.5.2-3+dhi1` publishes as `2.5.2`." (from the spec) A Debian version is `[epoch:]upstream[-revision]`, so:

- **`git 1:2.47.3-0+deb13u1`** loses the epoch `1:` and the revision `-0+deb13u1`: `2.47.3`.
- **`bash 5.2.37-2+b10`** loses the revision `-2` and the binNMU `+b10` (a rebuild with no source change): `5.2.37`.
- **`base-files 13.8+deb13u7`** has no hyphen, so no revision, but `+deb13u7` isn't dotted-numeric: `13.8`. "Fewer than three parts is published as it stands and never padded" (from the spec).
- **`tzdata 2026c-0+deb13u1`** stops at the letter: `2026`.
- **`ca-certificates 20250419`** is already a bare number.
- **`libc6:arm64`** is dpkg's name for an architecture-qualified package. The entry is plain `deb/libc6`, a name that's the same on every architecture.

Three more from deeper in the list show the epoch again:

```console runnable
$ docker run --rm --entrypoint dpkg-query localhost:5000/lab/labshell:1.0.0 -W zlib1g libcrypt1 librtmp1
libcrypt1:arm64	1:4.4.38-1
librtmp1:arm64	2.4+20151223.gitfa8646d.1-2+b5
zlib1g:arm64	1:1.3.dfsg+really1.3.1-1+b1
```

They publish as `deb/libcrypt1@4.4.38`, `deb/librtmp1@2.4` and `deb/zlib1g@1.3`. The zlib one shows the core is taken literally: `1.3.dfsg+really1.3.1` stops at `.dfsg`, so the entry says `1.3` even though the real upstream is 1.3.1.

Now count. dpkg knows 115 packages, and the descriptor has 114 `deb/` entries:

```console runnable
$ docker run --rm --entrypoint sh localhost:5000/lab/labshell:1.0.0 -c 'dpkg-query -W | wc -l'
115
$ docker run --rm --entrypoint dpkg-query localhost:5000/lab/labshell:1.0.0 -W -f='${Package} ${Version}\n' | grep '~'
init-system-helpers 1.69~deb13u1
libexpat1 2.8.3-1~deb13u1
libpcre2-8-0 10.46-1~deb13u2
libssl3t64 3.5.7-1~deb13u2
libsystemd0 257.13-1~deb13u1
libudev1 257.13-1~deb13u1
openssl 3.5.7-1~deb13u2
openssl-provider-legacy 3.5.7-1~deb13u2
```

`-f` sets dpkg-query's output format. It's in single quotes so that the shell leaves `${Package}` for dpkg-query to fill in. The missing package is `init-system-helpers`, and the tilde is why. dpkg sorts a tilde before everything, so `1.69~deb13u1` is *older* than `1.69`. The spec: "A tilde in the **upstream** half is the exception, and such a package is dropped rather than published … truncating there would state a version the content has not reached … The point is not expressible here, so nothing is stated. A tilde in the Debian revision is the ordinary rebuild marker and strips like the rest — `9.20.26-1~deb13u1` really is `9.20.26`." (from the spec) `init-system-helpers 1.69~deb13u1` has no hyphen, so the tilde is in the upstream half and the package is dropped. The other seven have their tilde after the hyphen, in the revision, so they strip normally. `libpcre2-8-0 10.46-1~deb13u2` publishes as `deb/libpcre2-8-0@10.46`, and `libssl3t64` as `deb/libssl3t64@3.5.7`.

The other derivation rules (from the spec):

- "Derivation applies to `kind: workload` only." A mixin's layers are a delta, "where a database is whatever its recipe happened to rewrite". A composition has one workload, "so a derived name has exactly one owner by construction".
- "Only packages a database records as **installed**. dpkg keeps a stanza for a package whose files are gone".
- "An entry is stated only where every platform the Kit publishes agrees on the package and its version." A package only one architecture has is dropped. So is one whose version differs between platforms.
- "A set does not re-derive." It carries its workload's entries through the `provides` union.
- Derived entries don't set the image's version annotation. labshell's `org.opencontainers.image.version` is `1.0.0`, from `version:`.

The staged `kit.yaml` shows how the frontend writes the result back. It keeps your header lines and rewrites the rest, with the derived entries added to `provides` inline and the capabilities re-indented by four spaces:

```console runnable
$ crane export --platform $P localhost:5000/lab/labshell:1.0.0 - | tar -xOf - usr/share/sandbox/kit/labshell/kit.yaml | head -n 40
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: workload
displayName: Lab shell
description: A plain Debian shell workload for the course
version: "1.0.0"
provides: ["labshell", deb/apt@3.0.3, deb/base-files@13.8, deb/base-passwd@3.6.7, deb/bash@5.2.37, … , deb/util-linux@2.41.5, deb/zlib1g@1.3]
capabilities:
    - type: com.docker.sandbox/sbx@1
    - type: com.docker.sandbox/network-policy@1
      config:
        runtime:
            allow: [deb.debian.org]
    - type: com.docker.sandbox/resources@1
      config:
        cpu: 2
        memory: 4g
    - type: com.docker.sandbox/agent-context@1
      config:
        filename: AGENTS.md
        content: |
            A plain Debian shell. Install tools with apt as root.
```

(The `provides` line is one line of 114 derived entries; `…` stands for 109 of them.) The descriptor annotation holds the same list as compact JSON. With 115 entries it's 3207 bytes, which matters for the size budget in the publishing section.

### A workload without BASH_ENV

`mini` is the smallest workload that passes the floor. Debian already has `bash`, so the recipe only adds the user:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: workload
displayName: Mini
version: "1.0.0"
provides: ["mini"]
capabilities:
  - type: com.docker.sandbox/sbx@1
build: |
  FROM debian:trixie-slim
  RUN groupadd --gid 1000 agent \
      && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash agent
  USER agent
  WORKDIR /home/agent
  ENTRYPOINT ["bash"]
```

It builds, because the floor's MUSTs are met: `/bin/sh`, `/bin/bash`, a `USER` that resolves in `/etc/passwd`. It has no `curl`, `git` or CA store, which the frontend's floor check doesn't test. `kit-tck`, the conformance tool this lesson covers near the end, warns about the one SHOULD it missed:

```console runnable
$ kit-tck validate localhost:5000/lab/mini:1.0.0
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/mini:1.0.0

linux/arm64
  warned
    ! sbx-persistent-env   image config sets no BASH_ENV, so the agent starts without the sandbox's
                           persistent environment [sbx@1]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.descriptor annotation; consumers
                           fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.schema-version annotation;
                           consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.capabilities annotation;
                           consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.built-by annotation; consumers
                           fall back to the platform manifest [SPEC-v3 §9.3]
  18 checks · 2 warned · 16 passed

✓ conforms

specification
  sbx@1          https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/capabilities/com.docker.sandbox/sbx@1.md
  SPEC-v3 §9.3   https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#93-annotations
```

A warning doesn't stop conformance: `✓ conforms`, exit 0. `18 checks · 2 warned` counts checks, not lines: `sbx-persistent-env` is one and `index-annotations` (four lines) is the other. The publishing section explains the index warnings. They appear on every kit pushed with the default attestations.

The agent in `mini` would still start, but anything it `export`s in one command is gone in the next. Its descriptor has 78 `provides` entries: `mini` plus 77 from `debian:trixie-slim`, whose 78 packages include the same dropped `init-system-helpers`:

```console runnable
$ docker run --rm debian:trixie-slim sh -c 'dpkg-query -W | wc -l'
78
$ docker run --rm debian:trixie-slim dpkg-query -W init-system-helpers
init-system-helpers	1.69~deb13u1
```

### Package an existing agent image

Docker publishes images with agents already installed (from the docs): "Docker's sandbox templates are published as `docker/sandbox-templates:<variant>`. They are based on Ubuntu and run as a non-root `agent` user with sudo access. Most variants include Git, Docker CLI, and common development tools like Node.js, Python, Go, and Java."

| Variant | Agent (from the docs) |
| --- | --- |
| `claude-code` | Claude Code |
| `claude-code-minimal` | Claude Code with a minimal toolset (no Node.js, Python, Go, or Java) |
| `codex` | OpenAI Codex |
| `copilot` | GitHub Copilot |
| `cursor-agent` | Cursor |
| `devin` | Devin CLI |
| `docker-agent` | Docker Agent |
| `droid` | Droid |
| `gemini` | Gemini CLI |
| `kiro` | Kiro |
| `opencode` | OpenCode |
| `shell` | No agent pre-installed. Use for manual agent setup. |

Two rules from the docs apply when you build on one. "`FROM` inherits the image's files and settings. If the image is also a published kit, its capabilities don't carry over. Declare network access, credentials, storage, and hooks in your own descriptor. To keep an existing kit's capabilities and add tools, compose a kit set." And "Your descriptor determines the kit format version. A v3 descriptor creates a v3 kit, including when you use a Docker template image as its base."

The docs' example packages the OpenCode image as a v3 workload. Its recipe is four lines (from the docs):

```dockerfile
FROM docker/sandbox-templates:opencode
USER agent
ENTRYPOINT ["opencode"]
CMD []
```

`USER agent` states the identity again, so the image config has it no matter what the base set last. `ENTRYPOINT` makes OpenCode the launch command. `CMD []` clears any default arguments the base image had. The descriptor (from the docs):

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: workload
capabilities:
  - type: com.docker.sandbox/sbx@1
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
        allow:
          - api.anthropic.com
          - opencode.ai
          - models.dev
          - registry.npmjs.org
          - pypi.org
          - files.pythonhosted.org
  - type: com.docker.sandbox/credential@1
    config:
      service: anthropic
      phase: runtime
      apiKey:
        name: ANTHROPIC_API_KEY
        proxyManaged: true
        inject:
          - domain: api.anthropic.com
            header: x-api-key
            format: "%s"
  - type: com.docker.sandbox/agent-context@1
    config:
      filename: AGENTS.md
      content: |
        OpenCode runs as the agent user. Python and uv are available.
        Use the project's environment and dependency configuration.
```

Every piece is from the capabilities section: the launch contract, the hosts OpenCode and its package managers reach, the Anthropic key injected by the proxy (its domain is in `runtime.allow`, as the credential's phase requires), and a profile named `AGENTS.md`.

### Your own base image

When no template fits, start from any Linux image and add the floor yourself. The docs' tutorial builds a Claude Code workload on Red Hat's UBI 9, in a directory `claude-team/` with `claude-team.yaml`, `claude-team.dockerfile` and `context.md`. The recipe comes in five parts (from the docs).

System packages, as root:

```dockerfile
FROM registry.access.redhat.com/ubi9/ubi:9.8
USER root
RUN dnf install -y bash ca-certificates curl-minimal git shadow-utils tar gzip \
    && dnf clean all
```

UBI uses `dnf`. `shadow-utils` provides `groupadd` and `useradd`. `tar` and `gzip` unpack the agent's installer.

The account, and the directories the agent writes to:

```dockerfile
RUN groupadd --gid 1000 agent \
    && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash agent \
    && mkdir -p /home/agent/workspace /home/agent/.local/bin \
        /home/agent/.local/share /home/agent/.local/state \
        /home/agent/.config/claude-team /home/agent/.docker/sandbox/locks \
    && chown -R agent:agent /home/agent
```

"Creating these directories during the build makes the agent their owner before Docker Sandboxes mounts the workspace and storage." (from the docs) A directory a mount creates later would belong to root.

Certificate trust. "HTTPS requests from the sandbox go through a proxy. Docker Sandboxes adds the proxy's certificate authority (CA) to the sandbox's trusted certificates when it starts. UBI keeps its certificates at a different path from the one `sbx` uses." (from the docs) So the recipe copies UBI's bundle to the Debian path and points every common tool at it:

```dockerfile
RUN update-ca-trust \
    && mkdir -p /usr/local/share/ca-certificates /etc/ssl/certs \
    && cp /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt
```

`SSL_CERT_FILE` is read by OpenSSL and Go, `CURL_CA_BUNDLE` by curl, `REQUESTS_CA_BUNDLE` by Python's requests, and `NODE_EXTRA_CA_CERTS` by Node.js. A corporate CA goes into `/etc/pki/ca-trust/source/anchors/` before `update-ca-trust`.

The persistent environment, for every kind of Bash:

```dockerfile
RUN touch /etc/sandbox-persistent.sh \
    && chown agent:agent /etc/sandbox-persistent.sh \
    && chmod 0644 /etc/sandbox-persistent.sh \
    && printf '%s\n' '. /etc/sandbox-persistent.sh' \
        > /etc/profile.d/sandbox-persistent.sh \
    && printf '%s\n' '. /etc/sandbox-persistent.sh' >> /home/agent/.bashrc
ENV HOME=/home/agent \
    PATH="/home/agent/.local/bin:${PATH}" \
    BASH_ENV=/etc/sandbox-persistent.sh
```

`BASH_ENV` covers non-interactive Bash, which is how the agent starts. The `profile.d` file covers login shells, and the `.bashrc` line covers interactive ones, such as a shell you open with `sbx exec`.

The agent, installed as the agent user:

```dockerfile
USER agent
ENV CLAUDE_ENV_FILE=/etc/sandbox-persistent.sh \
    IS_SANDBOX=1
ARG CLAUDE_VERSION
RUN curl -fsSL https://claude.ai/install.sh -o /tmp/install-claude.sh \
    && bash /tmp/install-claude.sh "${CLAUDE_VERSION}" \
    && rm /tmp/install-claude.sh
WORKDIR /home/agent/workspace
ENTRYPOINT ["claude", "--settings", "/home/agent/.config/claude-team/settings.json"]
CMD []
```

"Installing as `agent` puts Claude Code under `/home/agent/`, where that user can access it." (from the docs) Run as root, the installer would write under `/root/`. The base images doc gives the general rule: "Install system packages as `root`, and switch back to `agent` before installing tools in the agent's home directory." (from the docs) `CLAUDE_ENV_FILE` tells Claude Code which file to save environment variables in. `ARG CLAUDE_VERSION` is filled from the descriptor.

The descriptor starts with two arguments in two phases (from the docs):

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: workload
displayName: Team Claude Code
description: Claude Code with team defaults and API-key authentication
args:
  version:
    default: "2.1.278"
    pattern: '^[0-9]+\.[0-9]+\.[0-9]+$'
    buildArg: CLAUDE_VERSION
  model:
    default: sonnet
    enum: [sonnet, opus, haiku]
provides: ["claude@${{ kit.args.version }}"]
```

`version` has `buildArg`, so it's a build argument that fills `CLAUDE_VERSION`, and its value goes into `provides`. `model` has neither `buildArg` nor `env`, so it's resolved at create. Its capabilities (from the docs, merged here into one list):

```yaml
capabilities:
  - type: com.docker.sandbox/sbx@1
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
        allow:
          - api.anthropic.com:443
  - type: com.docker.sandbox/credential@1
    description: Anthropic API access
    config:
      service: anthropic
      phase: runtime
      apiKey:
        name: ANTHROPIC_API_KEY
        proxyManaged: true
        inject:
          - domain: api.anthropic.com
            header: x-api-key
            format: "%s"
  - type: com.docker.sandbox/lifecycle@1
    config:
      files:
        - path: /home/agent/.config/claude-team/settings.json
          content: |
            {"model": "${{ kit.args.model }}"}
          mode: "0644"
  - type: com.docker.sandbox/agent-context@1
    config:
      filename: CLAUDE.md
      contentFile: ./context.md
```

The lifecycle file is how a create-phase argument reaches the agent. The `ENTRYPOINT` reads `settings.json`, and the file's content is `{"model": "opus"}` or whatever was chosen. "Docker Sandboxes writes these files as UID 1000 after running install hooks. Use an absolute path the agent can write to, as in this example. Shell variables such as `$HOME` aren't expanded in the path." (from the docs) And for the profile: "When the sandbox runs, `sbx` writes a `CLAUDE.md` file in the parent directory of the mounted workspace. That file points Claude Code to your `context.md`. A `CLAUDE.md` in your project stays in place." (from the docs)

Running it takes a stored key, then the directory:

```console runnable
$ sbx secret set anthropic
$ sbx run --name claude-team ./claude-team
$ sbx run --name claude-team-opus ./claude-team \
    --kit-arg claude-team.model=opus
```

The lab can't run these: `sbx` needs a microVM, and the key is yours. Three iteration rules from the docs: "Restarting an existing sandbox won't pick up your edits", so test a change with a new sandbox name. "`sbx` reuses the local build when the source files and kit arguments are unchanged. Changing either can trigger a build, even for arguments such as `model` that only affect sandbox setup." And publishing takes the kit argument's name, not the Dockerfile's: "add `--build-arg version=<CLAUDE_VERSION>`. This flag uses the kit argument name, `version`, which the descriptor maps to the Dockerfile's `CLAUDE_VERSION`."

## Mixins

A mixin adds files and declarations to whatever workload it lands on. It has no launch command of its own that counts, and it can't assume anything about the base beyond the platform floor and what its `requires` names.

### A mixin is an overlay

The docs' tool-mixin tutorial states the model: "A mixin includes only the files its Dockerfile adds or changes. If you use a larger base image instead of `scratch`, the mixin won't include that image's unchanged files." And: "Docker Sandboxes adds the mixin's files to the workload's environment. The workload keeps its own startup command, user, and working directory." (from the docs)

So a mixin recipe ends `FROM scratch` and copies in only what it adds. The tutorial's Claude Code mixin downloads the binary for the right architecture in a build stage (from the docs):

```dockerfile
FROM debian:trixie-slim AS build
ARG CLAUDE_VERSION
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates
RUN case "$TARGETARCH" in \
      amd64) platform=linux-x64 ;; \
      arm64) platform=linux-arm64 ;; \
      *) echo "unsupported TARGETARCH: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && mkdir -p /out/usr/local/bin \
    && curl -fsSL "https://downloads.claude.ai/claude-code-releases/${CLAUDE_VERSION}/${platform}/claude" \
        -o /out/usr/local/bin/claude \
    && chmod 0755 /out/usr/local/bin/claude

FROM scratch
COPY --from=build /out/ /
```

"BuildKit supplies `TARGETARCH` to select the download for the image's Linux architecture." (from the docs) You met `TARGETARCH` in the multi-platform lessons: `amd64` or `arm64`, per platform being built. The `case` maps it to the vendor's names and fails loudly on anything else. Everything goes under `/out`, and the last stage copies `/out/` to `/`, so the mixin holds one file. The docs' gojq pattern does the same with a compiler (from the docs):

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
provides: ["gojq@0.12.17"]

build: |
  FROM golang:1.25 AS build
  RUN CGO_ENABLED=0 go install github.com/itchyny/gojq/cmd/gojq@v0.12.17

  FROM scratch
  COPY --from=build /go/bin/gojq /usr/local/bin/gojq
```

"`CGO_ENABLED=0` builds gojq without a dependency on the workload's C libraries." (from the docs) A static binary runs on Debian, Ubuntu or UBI alike.

The tutorial's descriptor adds the runtime access the tool needs (from the docs):

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
displayName: Claude Code mixin

args:
  version:
    default: "2.1.278"
    pattern: '^[0-9]+\.[0-9]+\.[0-9]+$'
    buildArg: CLAUDE_VERSION

provides: ["claude@${{ kit.args.version }}"]

capabilities:
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
        allow:
          - api.anthropic.com:443
  - type: com.docker.sandbox/credential@1
    config:
      service: anthropic
      phase: runtime
      apiKey:
        name: ANTHROPIC_API_KEY
        proxyManaged: true
        inject:
          - domain: api.anthropic.com
            header: x-api-key
            format: "%s"
```

"Keep the tool's access requirements in the mixin so they follow it when you use it with another workload." (from the docs) It's tested on Docker's v3 shell workload: `sbx run docker.io/docker/sbx-kit-shell:1.0.0 --name claude-mixin-test --kit ./claude-mixin`. And "Choose a workload that doesn't already provide Claude Code. Two kits that declare the same feature in `provides` conflict." (from the docs) That's why this mixin and the `claude-team` workload can't be combined.

### What a mixin's image config holds

A mixin is still an image with a config. The spec says what goes in it: "its image config records only what its recipe explicitly stated over its base — ENV (PATH reduced to the elements the recipe added), LABEL, EXPOSE, VOLUME, and, when set, ENTRYPOINT/CMD/USER/WORKDIR — never the base image's config. At assembly the additive fields (env, labels, ports, volumes) merge into the composed image, PATH by appending elements; the contract fields are ignored — they exist so a standalone `docker run` of the mixin behaves as authored." (from the spec)

motd's recipe stated nothing, so its config has only what any `FROM scratch` image gets:

```console runnable
$ crane config --platform $P localhost:5000/lab/motd:1.0.0 | jq .config
{
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  ],
  "WorkingDir": "/"
}
```

A declaration-only mixin has no recipe at all, and its config is empty:

```console runnable
$ crane config --platform $P localhost:5000/lab/needsjq:1.0.0 | jq "{config, rootfs}"
{
  "config": {},
  "rootfs": {
    "type": "layers",
    "diff_ids": [
      "sha256:4451cb51726ddd4a7a071946d5edb1bbe9e44f8168e0c4b4085b6aa7b1e00e26"
    ]
  }
}
```

Its single layer holds only the staged `kit.yaml`. "A **content-free mixin** is the staged descriptor alone: one layer." (from the spec)

To see the merge rules, the lab built `envmix`, a mixin that states everything a config can hold:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
version: "1.0.0"
provides: ["envmix"]
build: |
  FROM debian:trixie-slim AS build
  ENV BUILD_ONLY=1
  RUN mkdir -p /out/opt/envmix/bin && printf '#!/bin/sh\necho "TOOL_HOME=$TOOL_HOME"\n' > /out/opt/envmix/bin/envmix && chmod 0755 /out/opt/envmix/bin/envmix
  FROM scratch
  COPY --from=build /out/ /
  ENV TOOL_HOME=/opt/envmix PATH=/opt/envmix/bin:$PATH
  USER 0
  WORKDIR /opt/envmix
  ENTRYPOINT ["sh"]
```

```console runnable
$ docker buildx build -f envmix/envmix.yaml -t localhost:5000/lab/envmix:1.0.0 --push envmix/
…
#8 [build 1/2] FROM docker.io/library/debian:trixie-slim@sha256:a99cfc517144bc59b1978475ec53b46ecabec7e43635402ee5b77cc54cd1b20a
#9 [build 2/2] RUN mkdir -p /out/opt/envmix/bin && printf '#!/bin/sh\necho "TOOL_HOME=$TOOL_HOME"\n' > /out/opt/envmix/bin/envmix && chmod 0755 /out/opt/envmix/bin/envmix
#10 [stage-1 1/2] COPY --from=build /out/ /
#11 [stage-1 2/2] WORKDIR /opt/envmix
#12 [kit] stage sources /usr/share/sandbox/kit/envmix
$ crane config --platform $P localhost:5000/lab/envmix:1.0.0 | jq .config
{
  "User": "0",
  "Env": [
    "PATH=/opt/envmix/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "TOOL_HOME=/opt/envmix"
  ],
  "Entrypoint": [
    "sh"
  ],
  "WorkingDir": "/opt/envmix"
}
```

`BUILD_ONLY` is gone: it was set in the build stage, and "a build stage's config is discarded" (from the recipes). Only the final stage's config is the mixin's. The rest is what the recipe wrote. `printf`'s format is in single quotes, so the build stage's shell left `$TOOL_HOME` alone, and the script reads the variable when it runs.

Then a set of labshell and envmix. (Sets get their own section below. For now, it's a descriptor listing two published kits.)

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: set
version: "1.0.0"
kits:
  - ref: localhost:5000/lab/labshell:1.0.0
  - ref: localhost:5000/lab/envmix:1.0.0
```

```console runnable
$ crane config --platform $P localhost:5000/lab/shellset:1.0.0 | jq .config
{
  "User": "agent",
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/envmix/bin",
    "BASH_ENV=/etc/sandbox-persistent.sh",
    "TOOL_HOME=/opt/envmix"
  ],
  "Entrypoint": [
    "bash"
  ],
  "Cmd": [
    "-l"
  ],
  "WorkingDir": "/home/agent/workspace",
  "ArgsEscaped": true
}
$ docker run --rm localhost:5000/lab/shellset:1.0.0 -c "id -un; pwd; envmix; echo \$PATH"
agent
/home/agent/workspace
TOOL_HOME=/opt/envmix
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/envmix/bin
```

Each rule is visible:

- **The contract fields were ignored.** envmix said `USER 0`, `WORKDIR /opt/envmix` and `ENTRYPOINT ["sh"]`. The set runs as `agent` in the workspace under `bash -l`, all from labshell.
- **`TOOL_HOME` merged**, so the tool finds it. The recipes explain why the final stage is the right place: "A mixin's additive config merges, so this reaches the composed image and the agent process; an /etc/profile.d drop would only reach a login shell." (from the recipes)
- **`PATH` was appended.** envmix put `/opt/envmix/bin` *first*; in the set it's *last*. A mixin can add to `PATH`, but it can't shadow the workload's commands.

A merged variable other than `PATH` has one owner: "A merged env key other than `PATH` is first-writer-owned: a second kit may restate the same value, and a different one refuses the composition. Keep `ENV` to keys the tool owns." (from the recipes) A key like `LANG` or `TERM` that a base may already set belongs in a login profile instead.

### A layer replaces, it doesn't merge

A mixin's file replaces the workload's file at the same path. Debian ships an `/etc/motd`:

```console runnable
$ docker run --rm --entrypoint cat debian:trixie-slim /etc/motd | head -n 3

The programs included with the Debian GNU/Linux system are free software;
the exact distribution terms for each program are described in the
```

`labteam`, the set in the next section, stacks the motd mixin on labshell (which is Debian). Its `/etc/motd` is the mixin's:

```console runnable
$ docker run --rm localhost:5000/lab/labteam:1.0.0 -c "cat /etc/motd; labtool; ls /usr/share/sandbox/kit"
hello world
labtool 1.2.0 mode=unset
labshell
labteam
labtool
motd
```

The recipes list what can't travel in an overlay for this reason: "apt packages (they need the composed base's dpkg database and their shared-library closure), and anything that must *merge* into a file the base also writes, since a layer replaces a file rather than merging it." (from the recipes) An apt package in a mixin would bring files but no entry in the workload's `/var/lib/dpkg/status`, and its libraries might not match the workload's. Install apt packages in the workload, or from an install hook that runs `apt-get` as root at create (with the mirror in the install-phase allow list).

(`labtool` printed `mode=unset` because `docker run` doesn't write lifecycle files. In a sandbox, `sbx` would have written the mode file.)

### Home ownership

This is the mistake the spec singles out for mixins. "A mixin's **directory entries replace the base's** at the paths they name, owner included … A mixin **MUST NOT** ship `/home` owned by anyone but root, or `/home/agent` by anyone but uid `1000`. Either inversion takes the home from the user who needs it — `/home` handed to the agent, or `$HOME` taken from it — whatever the base had. A mixin that ships neither leaves the base's in place." (from the spec)

A layer that contains `home/agent/.lab/config` also contains entries for `home` and `home/agent`, with owners. Those entries replace the workload's. The recipes spell out both failures: "`/home` owned by uid 1000 hands the agent a directory it should not own. `/home/agent` owned by root takes `$HOME` from the agent user — and the entrypoint runs as that user, so its own `chown` would be a no-op." (from the recipes)

The lab built one mixin, `badhome`, five ways. Version 1.0.0 copies a file straight in:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
version: "1.0.0"
provides: ["badhome"]
build: |
  FROM scratch
  COPY <<EOT /home/agent/.lab/config
  a=1
  EOT
```

```console runnable
$ crane export --platform $P localhost:5000/lab/badhome:1.0.0 - | tar -tvf - | grep " home"
drwxr-xr-x 0/0               0 2026-09-29 04:52 home
drwxr-xr-x 0/0               0 2026-09-29 04:52 home/agent
drwxr-xr-x 0/0               0 2026-09-29 04:52 home/agent/.lab
-rw-r--r-- 0/0               4 2026-09-29 04:52 home/agent/.lab/config
$ kit-tck validate localhost:5000/lab/badhome:1.0.0
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/badhome:1.0.0

linux/arm64
  failed
    ✗ overlay-home-ownership the overlay ships /home/agent owned by uid 0; its entry replaces the
                             base's, and the agent user (uid 1000) must own it [SPEC-v3 §10]
  warned
    ! index-annotations      index carries no vnd.docker.sandbox.kit.descriptor annotation;
                             consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations      index carries no vnd.docker.sandbox.kit.schema-version annotation;
                             consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations      index carries no vnd.docker.sandbox.kit.built-by annotation; consumers
                             fall back to the platform manifest [SPEC-v3 §9.3]
  18 checks · 1 failed · 1 warned · 16 passed

✗ does not conform

specification
  SPEC-v3 §10    https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#10-the-oci-layout
  SPEC-v3 §9.3   https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#93-annotations
```

`grep " home"` matches entries whose path starts with `home` (the space before it is the column gap). `COPY` created the missing parents as root, `0/0`, and the build passed: the frontend doesn't check this. `kit-tck` does, and exits 1. Stacked on labshell, this layer would make `/home/agent` root's, and the agent couldn't write its own home.

The obvious fix, `COPY --chown=1000:1000`, is the first trap in the recipes:

```console runnable
$ crane export --platform $P localhost:5000/lab/badhome:1.0.1 - | tar -tvf - | grep " home"
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent/.lab
-rw-r--r-- 1000/1000         4 2026-09-29 04:52 home/agent/.lab/config
$ kit-tck validate localhost:5000/lab/badhome:1.0.1
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/badhome:1.0.1

linux/arm64
  failed
    ✗ overlay-home-ownership the overlay ships /home owned by uid 1000; its entry replaces the
                             base's, and root must own it [SPEC-v3 §10]
  warned
…
  18 checks · 1 failed · 1 warned · 16 passed

✗ does not conform
…
```

"BuildKit chowns every parent it creates" (from the recipes), so now `/home` itself belongs to the agent. The third trap chowns one level too deep, from a build stage:

```yaml
build: |
  FROM debian:trixie-slim AS stage
  RUN mkdir -p /out/home/agent/.lab \
   && printf 'a=1\n' > /out/home/agent/.lab/config \
   && chown -R 1000:1000 /out/home/agent/.lab
  FROM scratch
  COPY --from=stage /out/ /
```

```console runnable
$ crane export --platform $P localhost:5000/lab/badhome:1.0.2 - | tar -tvf - | grep " home"
drwxr-xr-x 0/0               0 2026-09-29 04:52 home
drwxr-xr-x 0/0               0 2026-09-29 04:52 home/agent
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent/.lab
-rw-r--r-- 1000/1000         4 2026-09-29 04:52 home/agent/.lab/config
$ kit-tck validate localhost:5000/lab/badhome:1.0.2 | grep -A2 -E "✗|checks"
    ✗ overlay-home-ownership the overlay ships /home/agent owned by uid 0; its entry replaces the
                             base's, and the agent user (uid 1000) must own it [SPEC-v3 §10]
  warned
--
  18 checks · 1 failed · 1 warned · 16 passed

✗ does not conform

specification
```

`mkdir -p` created `/out/home` and `/out/home/agent` as root, and the chown started below them. The recipes list all three traps together:

```dockerfile
COPY --chown=1000:1000 x /home/agent/x   # BuildKit chowns every parent it creates → /home is 1000
RUN chown -R 1000:1000 /out              # same result, via the staging root
RUN chown -R 1000:1000 /out/home/agent/x # one level too deep → /home/agent stays root
```

The idiom starts the chown exactly at the agent's home. Version 1.0.3 changes one path:

```yaml
build: |
  FROM debian:trixie-slim AS stage
  RUN mkdir -p /out/home/agent/.lab \
   && printf 'a=1\n' > /out/home/agent/.lab/config \
   && chown -R 1000:1000 /out/home/agent
  FROM scratch
  COPY --from=stage /out/ /
```

```console runnable
$ crane export --platform $P localhost:5000/lab/badhome:1.0.3 - | tar -tvf - | grep " home"
drwxr-xr-x 0/0               0 2026-09-29 04:52 home
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent/.lab
-rw-r--r-- 1000/1000         4 2026-09-29 04:52 home/agent/.lab/config
$ kit-tck validate localhost:5000/lab/badhome:1.0.3 | grep -E "checks|conform"
  18 checks · 1 warned · 17 passed
✓ conforms
```

`/home` is root's and `/home/agent` down is the agent's: the shape the base already had. "Numeric ids, because `scratch` carries no `/etc/passwd` for a name to resolve against." (from the recipes) The final stage copies the tree as it is, owners included.

Version 1.0.4 gets the same result without a `RUN`, by building the home in its own `scratch` stage and copying that stage under `/home/`:

```yaml
build: |
  FROM scratch AS home
  COPY --chown=1000:1000 <<EOT /agent/.lab/config
  a=1
  EOT
  FROM scratch
  COPY --from=home / /home/
```

```console runnable
$ crane export --platform $P localhost:5000/lab/badhome:1.0.4 - | tar -tvf - | grep " home"
drwxr-xr-x 0/0               0 2026-09-29 04:52 home
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent
drwxr-xr-x 1000/1000         0 2026-09-29 04:52 home/agent/.lab
-rw-r--r-- 1000/1000         4 2026-09-29 04:52 home/agent/.lab/config
$ kit-tck validate localhost:5000/lab/badhome:1.0.4 | grep -E "checks|conform"
  18 checks · 1 warned · 17 passed
✓ conforms
```

In the `home` stage, `--chown` made `/agent` and `/agent/.lab` the agent's. The second `COPY` created `/home` as root and copied the stage's contents into it, not the stage's root directory itself. No `RUN` means no shell and no emulation, so it builds for any platform.

The best fix is to stay out of the home: "Prefer `/usr/local` and `/opt`, and **avoid the agent's home entirely** where you can — whatever is at `/home/agent` on the composed base may be a mounted volume, and staging there is how the ownership traps below get hit." (from the recipes) A config file the agent needs at a home path can also come from `lifecycle@1`'s `files`, which `sbx` writes as uid 1000 at create.

### Every other owner

`overlay-home-ownership` checks two directories. It doesn't check anything else. "**Foreign owners ride along in package trees.** npm and PyPI tarballs and vendor release archives preserve whatever uid the publisher's machine had, and `cp -a` or `tar -x` carries it in — real examples are `501:20` (a macOS developer), `1001:1001` and `2000:2000` (CI runners)." (from the recipes) On a base where uid 501 is a real account, that account owns your tool's files and can rewrite them.

The lab made a tarball the way a Mac would, and unpacked it the way an installer would:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
version: "1.0.0"
provides: ["footool"]
build: |
  FROM debian:trixie-slim AS build
  RUN mkdir -p /src/footool/bin \
   && printf '#!/bin/sh\necho footool 1.0.0\n' > /src/footool/bin/footool \
   && chmod 0755 /src/footool/bin/footool \
   && tar -C /src --numeric-owner --owner=501 --group=20 -czf /footool.tgz footool
  RUN mkdir -p /out/opt && tar -C /out/opt -xzf /footool.tgz
  FROM scratch
  COPY --from=build /out/ /
```

`--owner=501 --group=20` stamps those ids into the archive, as a Mac user's `tar` would. Extracting as root restores owners from the archive, which is GNU tar's default for root. The recipes' check exports an OCI layout and counts owners across every layer:

```console runnable
$ docker buildx build -f foreign/foreign.yaml --output type=oci,dest=/home/learner/lab/foreign-oci,tar=false foreign/
…
#10 [build 3/3] RUN mkdir -p /out/opt && tar -C /out/opt -xzf /footool.tgz
#11 [stage-1 1/1] COPY --from=build /out/ /
#12 [kit] stage sources /usr/share/sandbox/kit/foreign
$ for b in /home/learner/lab/foreign-oci/blobs/sha256/*; do tar --numeric-owner -tvf "$b" 2>/dev/null; done | awk "{print (\$2 ~ /\\//) ? \$2 : \$3\"/\"\$4}" | sort | uniq -c | sort -rn
      8 0/0
      3 501/20
$ for b in /home/learner/lab/foreign-oci/blobs/sha256/*; do tar --numeric-owner -tvf "$b" 2>/dev/null; done | grep -v " 0/0 "
drwxr-xr-x 501/20            0 2026-09-29 04:52 opt/footool/
drwxr-xr-x 501/20            0 2026-09-29 04:52 opt/footool/bin/
-rwxr-xr-x 501/20           29 2026-09-29 04:52 opt/footool/bin/footool
$ kit-tck validate --layout /home/learner/lab/foreign-oci latest | grep -E "checks|conform"
  18 checks · 18 passed
✓ conforms
```

How the loop works:

- **`--output type=oci,dest=…,tar=false`** writes the image as an OCI layout directory instead of pushing it. Its `blobs/sha256/` holds every blob: layers, config, manifests.
- **`tar --numeric-owner -tvf "$b"`** lists a layer blob with numeric owners. JSON blobs aren't tar files, so their errors go to `/dev/null`.
- **The `awk`** prints the owner column. GNU tar prints owners as `0/0` in column 2. The `? :` handles listings that print user and group as separate columns.
- **`sort | uniq -c | sort -rn`** counts each owner, most common first.

Eight entries are root's and three belong to a Mac user, and `kit-tck` passed it with no warning (`--layout` judges a local layout; the `kit-tck` section covers it). "Every count should be `0/0` or `1000/1000`." (from the recipes) The fix: "Normalize a copied package tree with `chown -R 0:0`, which is what a root-run install leaves anyway — the agent needs write access to a *prefix directory* to add packages, not to the tool's own tree." (from the recipes)

```console runnable
$ grep -n chown foreign/foreign.yaml
12:  RUN mkdir -p /out/opt && tar -C /out/opt -xzf /footool.tgz && chown -R 0:0 /out/opt/footool
$ for b in /home/learner/lab/foreign-oci/blobs/sha256/*; do tar --numeric-owner -tvf "$b" 2>/dev/null; done | awk "{print (\$2 ~ /\\//) ? \$2 : \$3\"/\"\$4}" | sort | uniq -c | sort -rn
     11 0/0
```

### Links the overlay doesn't resolve

"A mixin **SHOULD NOT** ship a symlink its own layers do not resolve. The base it lands on is unknown, so a link into it resolves only where a base happens to supply the target" (from the spec). This one points at a Python that labshell doesn't have:

```yaml
build: |
  FROM debian:trixie-slim AS build
  RUN mkdir -p /out/usr/local/bin && ln -s /usr/bin/python3 /out/usr/local/bin/py
  FROM scratch
  COPY --from=build /out/ /
```

```console runnable
$ crane export --platform $P localhost:5000/lab/links:1.0.0 - | tar -tvf - | grep usr/local/bin/py
lrwxrwxrwx 0/0               0 2026-09-29 04:52 usr/local/bin/py -> /usr/bin/python3
$ kit-tck validate localhost:5000/lab/links:1.0.0 | grep -B1 -A3 "overlay-links"
  warned
    ! overlay-links-resolve /usr/local/bin/py links to /usr/bin/python3, which does not resolve
                            within the overlay's own layers [SPEC-v3 §10]
    ! index-annotations     index carries no vnd.docker.sandbox.kit.descriptor annotation; consumers
                            fall back to the platform manifest [SPEC-v3 §9.3]
$ kit-tck validate localhost:5000/lab/links:1.0.0 | grep -E "checks|conform"
  18 checks · 2 warned · 16 passed
✓ conforms
```

It's a warning, not a failure, because a link into the base can be deliberate when `requires` guarantees the target. If the mixin needs Python, it should say so with `requires: ["deb/python3 >= 3.11"]`, which only a workload with Python satisfies.

```quiz
id: mixin-home
question: "A mixin's recipe is `FROM scratch` followed by `COPY --chown=1000:1000 settings.json /home/agent/.config/tool/settings.json`. It builds. What does `kit-tck validate` say, and why?"
options:
  - text: "It fails overlay-home-ownership: BuildKit gave the parents it created, /home included, to uid 1000"
    correct: true
  - text: "It conforms, because every entry is owned by the agent user"
    why: "`/home` must be root's. The layer's `/home` entry would replace the workload's, handing the agent a directory it shouldn't own."
  - text: "It fails because a mixin may not write under /home/agent at all"
    why: "It may, with the right owners: root on `/home`, uid 1000 from `/home/agent` down. The recipes only advise avoiding it."
  - text: "The build fails, because the frontend checks home ownership"
    why: "The frontend doesn't check it. The build succeeds and only `kit-tck` catches it."
explain: "Stage the tree under `/out`, `chown -R 1000:1000 /out/home/agent`, and copy `/out/` into `scratch`. Or use a `scratch` stage for the home and `COPY --from=home / /home/`. Better still, put the file under `/opt` or write it with `lifecycle@1` files."
```

```quiz
id: mixin-config
question: "A mixin's final stage sets `ENV TOOL_HOME=/opt/tool`, `USER root` and `ENTRYPOINT [\"tool\"]`. It's composed with labshell. What does the agent see?"
options:
  - text: "TOOL_HOME is set; the agent still runs as agent under bash -l"
    correct: true
  - text: "The sandbox runs `tool` as root, because the mixin's config is newer"
    why: "At assembly the contract fields (entrypoint, cmd, user, workdir) of a mixin are ignored. They only matter for a standalone `docker run` of the mixin."
  - text: "Nothing: a mixin's image config never reaches the composed image"
    why: "The additive fields do: env, labels, ports and volumes merge, and PATH is appended."
  - text: "The composition is refused, because two kits set an entrypoint"
    why: "Only the workload's contract fields count, so there's nothing to conflict."
explain: "The lab's envmix showed it: the set's config kept labshell's user, workdir, entrypoint and cmd, merged TOOL_HOME, and appended the mixin's PATH element at the end."
```

## Kit sets

"A kit set gives your team one kit to run, with the tools and versions you've chosen. You list the kits to include, add any settings the combined environment needs, and publish the result." (from the docs) The source descriptor says `kind: set`. The build resolves the listed kits and "merges them into one ordinary kit. Their roles — and the fact that there were several — survive only as the pinned `kits:` record in the published descriptor." (from the spec)

The rules for what goes in a set (from the docs):

- "A set can contain one workload and any number of mixins … You can also make a set of only mixins, to share tools and settings that users add to a workload with `--kit`."
- "A set that includes a workload publishes as `kind: workload`. A set containing only mixins publishes as `kind: mixin` … Only the source descriptor uses `kind: set`."
- "The set gets its software and files from the `kits:` list. It doesn't have a Dockerfile, a `dockerfile:` field, or a `build:` block. To include more software or static files, package them in a workload or mixin, publish that kit, and add it to the list."
- "Every `ref` must be a published registry reference. Local paths and Git URLs aren't accepted as components, even when building the set from local source."

The frontend enforces the last two:

```console runnable
$ docker buildx build -f bad/localset/localset.yaml bad/localset/
…
localset.yaml:5
--------------------
   3 |     kind: set
   4 |     kits:
   5 | >>>   - ref: ./labtool
   6 |     
--------------------
ERROR: failed to build: failed to solve: kits[0]: ref "./labtool" is a local path; a set's kits are published kit images, so the set stays reproducible away from the directory it was written in
$ docker buildx build -f buildset/buildset.yaml buildset/
…
buildset.yaml:7
--------------------
   6 |       - ref: localhost:5000/lab/labshell:1.0.0
   7 | >>> build: |
   8 | >>>   FROM scratch
   9 | >>>   COPY <<EOT /etc/extra
  10 | >>>   x
  11 | >>>   EOT
  12 |     
--------------------
ERROR: failed to build: failed to solve: kits: and an inline build: block are both declared; a set's content is the kits it lists, so it declares no recipe
```

The first is why you publish a kit before a set can use it, even in a local registry like the lab's.

### The lab's set: labteam

labteam puts labshell, labtool and motd together, lets the user choose labtool's mode, and adds one network rule and one line of guidance:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: set
displayName: Lab team
description: The lab shell with labtool and the message of the day
version: "1.0.0"

args:
  lint_mode:
    default: check
    enum: [check, fix]

kits:
  - ref: localhost:5000/lab/labshell:1.0.0
  - ref: localhost:5000/lab/labtool:1.2.0
    args:
      mode: ${{ kit.args.lint_mode }}
  - ref: localhost:5000/lab/motd:1.0.0

capabilities:
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
        allow: [packages.example.com:443]
  - type: com.docker.sandbox/agent-context@1
    config:
      content: |
        Team rule: run labtool before you report a task done.
```

- **`args.lint_mode`** is the set's own argument, with the same default and enum as labtool's `mode`.
- **`kits:`** lists three published references. Each can carry `args:` for that kit. labtool's `mode` gets `${{ kit.args.lint_mode }}`, a reference to the set's argument, which **re-exports** it under a new name. A literal like `mode: fix` would **pin** it instead.
- **`capabilities`** are the set's own additions. The components bring their own network rules and credentials, "so the set doesn't need to repeat them" (from the docs).
- **The agent-context has no `filename`.** "The workload chooses the instruction filename. If you add instructions with an `agent-context` capability on the set, leave out the filename." (from the docs)

The build pulls each kit, merges them, and stages the result:

```console runnable
$ docker buildx build -f labteam/labteam.yaml -t localhost:5000/lab/labteam:1.0.0 --push labteam/
#0 building with "default" instance using docker driver
#1 [internal] load build definition from labteam.yaml
#3 docker-image://docker.io/docker/sandbox-kit:3@sha256:72f3dbc001c56941166d1c24077111a0e9708df981c9db58d7f503b02897bb02
#4 [internal] load kit descriptor labteam.yaml · sandbox-kit 3.0.0-m.6 (fbd51695)
#6 [kit] localhost:5000/lab/labshell:1.0.0
#8 [kit] localhost:5000/lab/labtool:1.2.0
#10 [kit] localhost:5000/lab/motd:1.0.0
#11 [kit] merge the set's kits
#11 merging 0.0s done
#12 [kit] stage guidance /usr/share/sandbox/kit/labteam/context.md
#13 [kit] stage sources /usr/share/sandbox/kit/labteam
```

Steps `#6` to `#10` resolve each reference and read its published descriptor. No recipe runs: a set builds nothing. `#11` merges declarations, `#12` writes the combined guidance, and `#13` stages the set's own `kit.yaml`. The merged descriptor, with the 114 derived entries counted instead of printed:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labteam:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq "del(.provides) + {provides_not_deb: (.provides|map(select(startswith(\"deb/\")|not))), provides_count: (.provides|length)}"
{
  "schemaVersion": "3",
  "displayName": "Lab team",
  "description": "The lab shell with labtool and the message of the day",
  "version": "1.0.0",
  "licenses": [
    "MIT"
  ],
  "kind": "workload",
  "capabilities": [
    {
      "type": "com.docker.sandbox/network-policy@1",
      "config": {
        "runtime": {
          "allow": [
            "deb.debian.org",
            "api.example.com:443",
            "packages.example.com:443"
          ]
        }
      }
    },
    {
      "type": "com.docker.sandbox/sbx@1"
    },
    {
      "type": "com.docker.sandbox/credential@1",
      "optional": true,
      "config": {
        "apiKey": {
          "inject": [
            {
              "domain": "api.example.com",
              "format": "Bearer %s",
              "header": "Authorization"
            }
          ],
          "name": "LAB_API_KEY",
          "proxyManaged": true
        },
        "phase": "runtime",
        "service": "labapi"
      },
      "description": "Lab API access for labtool"
    },
    {
      "type": "com.docker.sandbox/resources@1",
      "config": {
        "cpu": 2,
        "memory": "4g"
      }
    },
    {
      "type": "com.docker.sandbox/lifecycle@1",
      "config": {
        "files": [
          {
            "content": "${{ kit.args.lint_mode }}",
            "path": "/home/agent/.config/labtool/mode"
          }
        ]
      }
    },
    {
      "type": "com.docker.sandbox/agent-context@1",
      "config": {
        "contentFile": "/usr/share/sandbox/kit/labteam/context.md",
        "filename": "AGENTS.md"
      }
    }
  ],
  "args": {
    "lint_mode": {
      "default": "check",
      "enum": [
        "check",
        "fix"
      ]
    }
  },
  "kits": [
    {
      "ref": "localhost:5000/lab/labshell:1.0.0",
      "digest": "sha256:bcbbb808a2b795e44c7ea1d7b0876b51baea55d2205861a64dc897e9ed113bb0"
    },
    {
      "ref": "localhost:5000/lab/labtool:1.2.0",
      "digest": "sha256:a57c6f327334f44a1f0f2fe1dfe3d96bc4b5c445222590fe5953194ecd0203f4",
      "args": {
        "mode": "${{ kit.args.lint_mode }}"
      }
    },
    {
      "ref": "localhost:5000/lab/motd:1.0.0",
      "digest": "sha256:994595b976cfa175c0ee6be22ffb29e284b6857f7386da7a2b1e95e9f0349026"
    }
  ],
  "provides_not_deb": [
    "labshell@1.0.0",
    "labtool@1.2.0",
    "motd@1.0.0"
  ],
  "provides_count": 117
}
```

Each field follows a rule from the spec's merge table (§9.5). Here they are next to what labteam shows:

| Declaration | Rule (from the spec) | In labteam |
| --- | --- | --- |
| kind | "`workload` when one of them is a workload, `mixin` when they all are mixins. Two workloads is an error." | `workload`, from labshell |
| `provides` | "Union. They are facts about content that travelled in." | Each kit's name with its version (`labshell@1.0.0`, `motd@1.0.0`), plus labshell's 114 `deb/` entries: 117 |
| `requires`, `integrates` | "Union **minus** entries the set satisfies itself" | None here. The devset example below shows the dropping |
| `conflicts` | "Union." | None here |
| `licenses` | "Union. The artifact ships every one of their layers, so a narrower list would misreport it" | `MIT`, from labtool |
| `args` | "The set's own. The listed Kits' are answered at publish, pinned or re-exported." | Only `lint_mode`. labtool's `version` and `mode` are gone |
| Display fields | "The set's own" | `Lab team` and its description |
| `network-policy` | "Allow and deny union per phase." | labshell's, labtool's and the set's hosts, in one list |
| `lifecycle@1` | "Install hooks, startup hooks, and files concatenate in composition order. Two of them writing one file path is an error" | labtool's file, its content now `${{ kit.args.lint_mode }}` |
| `resources@1` | "At most one of them may declare each; an identical restatement is the same ask, anything else is an error." | labshell's |
| `agent-context@1` | "At most one of them states `filename`. The bodies concatenate into one staged file" | `AGENTS.md` from labshell, the body in a staged `context.md` |
| `optional` | "An entry any of them requires is required in the merged kit" | labtool's credential stays optional: nobody else requires it |

`kits:` is the record of what was merged: each `ref` with the digest it resolved to, and the argument answers. The re-exported `mode` still reads `${{ kit.args.lint_mode }}`, "that reference survives into the merged descriptor for the set's declaration to bound and create to resolve" (from the spec). A pinned value would read `fix`.

The combined guidance marks where each part came from:

```console runnable
$ crane export --platform $P localhost:5000/lab/labteam:1.0.0 - | tar -xOf - usr/share/sandbox/kit/labteam/context.md
<!-- from localhost:5000/lab/labshell:1.0.0 -->
A plain Debian shell. Install tools with apt as root.

<!-- from localhost:5000/lab/labtool:1.2.0 -->
Run `labtool` to check the project. Its mode, check or fix, is in
/home/agent/.config/labtool/mode.

<!-- from the set descriptor -->
Team rule: run labtool before you report a task done.
```

The `<!-- … -->` lines are HTML comments, invisible when the Markdown is rendered. motd has no guidance, so it has no section. The set's own words come last.

### Layers are preserved

"Merging **MUST** preserve those Kits' own layers rather than repacking their content, so the merged Kit's blobs stay shared with the Kits it was built from." (from the spec) labteam's twelve layers against its components':

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labteam:1.0.0 | jq "{layers: [.layers[]|{digest: .digest[0:19], size}], annotations: (.annotations|del(.[\"vnd.docker.sandbox.kit.descriptor\"]))}"
{
  "layers": [
    {
      "digest": "sha256:bd36565c0fde",
      "size": 30189691
    },
    {
      "digest": "sha256:ed2801e4625f",
      "size": 36594552
    },
    {
      "digest": "sha256:868d38f47905",
      "size": 3372
    },
    {
      "digest": "sha256:4f4fb700ef54",
      "size": 32
    },
    {
      "digest": "sha256:eaf8b47cf9ac",
      "size": 1787
    },
    {
      "digest": "sha256:aa456d055072",
      "size": 243
    },
    {
      "digest": "sha256:2aed65b89980",
      "size": 286
    },
    {
      "digest": "sha256:e618f53002ed",
      "size": 899
    },
    {
      "digest": "sha256:b145226625f4",
      "size": 142
    },
    {
      "digest": "sha256:d69c0c5dca57",
      "size": 594
    },
    {
      "digest": "sha256:ee8c402ff678",
      "size": 417
    },
    {
      "digest": "sha256:71be06fb7efc",
      "size": 1955
    }
  ],
  "annotations": {
    "org.opencontainers.image.description": "The lab shell with labtool and the message of the day",
    "org.opencontainers.image.licenses": "MIT",
    "org.opencontainers.image.title": "Lab team",
    "org.opencontainers.image.version": "1.0.0",
    "vnd.docker.sandbox.kit.built-by": "{\"name\":\"docker/sandbox-kit\",\"version\":\"3.0.0-m.6\",\"revision\":\"fbd51695117b1de52db2b2674019dd6b629ba0ba\"}",
    "vnd.docker.sandbox.kit.capabilities": "com.docker.sandbox/agent-context@1,com.docker.sandbox/credential@1,com.docker.sandbox/lifecycle@1,com.docker.sandbox/network-policy@1,com.docker.sandbox/resources@1,com.docker.sandbox/sbx@1",
    "vnd.docker.sandbox.kit.schema-version": "3"
  }
}
$ for k in labshell:1.0.0 labtool:1.2.0 motd:1.0.0; do echo "$k"; crane manifest --platform $P localhost:5000/lab/$k | jq -r ".layers[] | .digest[0:19] + \" \" + (.size|tostring)"; done
labshell:1.0.0
sha256:bd36565c0fde 30189691
sha256:ed2801e4625f 36594552
sha256:868d38f47905 3372
sha256:4f4fb700ef54 32
sha256:eaf8b47cf9ac 1787
labtool:1.2.0
sha256:aa456d055072 243
sha256:2aed65b89980 286
sha256:e618f53002ed 899
motd:1.0.0
sha256:b145226625f4 142
sha256:d69c0c5dca57 594
```

`.digest[0:19]` keeps `sha256:` and the first 12 hex digits so the lines are short. The first ten layers are labshell's five, labtool's three and motd's two, with the same digests and sizes, so they're the same blobs. Only the last two layers are new. A machine that already has labshell has to download only those small ones. `4f4fb700ef54`, 32 bytes, is a gzipped empty tar: labshell's `WORKDIR /home/agent/workspace` got a layer, but the `RUN` before it had already made that directory, so the layer holds nothing. labshell's fifth layer, `eaf8b47cf9ac`, is its staged sources.

The last two are the set's own. The lab looked inside the same two layers of `shellset`, the set from the mixins section:

```console runnable
$ for d in $(crane manifest --platform $P localhost:5000/lab/shellset:1.0.0 | jq -r ".layers[-2:][].digest"); do echo "$d"; crane blob localhost:5000/lab/shellset@$d | tar -tzvf -; done
sha256:3dac45744d325712cff9e5b52b42941d81e935695706cbc62cf73084714a2c35
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/share/
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/share/sandbox/
drwxr-xr-x 0/0               0 2026-09-29 04:53 usr/share/sandbox/kit/
drwxr-xr-x 0/0               0 2026-09-29 04:53 usr/share/sandbox/kit/shellset/
-rw-r--r-- 0/0             102 2026-09-29 04:53 usr/share/sandbox/kit/shellset/context.md
sha256:562937b8d76618af05f81920f2ea8c0feab5433913c97663fdf57d5ddf76365c
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/share/
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/share/sandbox/
drwxr-xr-x 0/0               0 2026-09-29 04:52 usr/share/sandbox/kit/
drwxr-xr-x 0/0               0 2026-09-29 04:53 usr/share/sandbox/kit/shellset/
-rw-r--r-- 0/0            3912 2026-09-29 04:53 usr/share/sandbox/kit/shellset/kit.yaml
```

`.layers[-2:]` is jq for the last two array items. `crane blob` downloads one blob by digest, and `tar -tzvf -` lists the gzipped tar. One layer holds the combined guidance, the other the merged descriptor. shellset's set declared no guidance, and labshell's still came through:

```console runnable
$ crane export --platform $P localhost:5000/lab/shellset:1.0.0 - | tar -xOf - usr/share/sandbox/kit/shellset/context.md
<!-- from localhost:5000/lab/labshell:1.0.0 -->
A plain Debian shell. Install tools with apt as root.
```

Every component's staged sources travel too, since they're in the component layers. "A merged Kit **MUST** carry the staged sources of every Kit it lists, beside its own, so that `ls /usr/share/sandbox/kit/` inside it enumerates what it was built from." (from the spec)

```console runnable
$ crane export --platform $P localhost:5000/lab/labteam:1.0.0 - | tar -tvf - | grep usr/share/sandbox
drwxr-xr-x 0/0               0 2026-09-29 04:06 usr/share/sandbox
drwxr-xr-x 0/0               0 2026-09-29 04:09 usr/share/sandbox/kit
drwxr-xr-x 0/0               0 2026-09-29 04:09 usr/share/sandbox/kit/labteam
-rw-r--r-- 0/0            4956 2026-09-29 04:09 usr/share/sandbox/kit/labteam/kit.yaml
-rw-r--r-- 0/0             338 2026-09-29 04:09 usr/share/sandbox/kit/labteam/context.md
drwxr-xr-x 0/0               0 2026-09-29 04:06 usr/share/sandbox/kit/motd
-rw-r--r-- 0/0             146 2026-09-29 04:06 usr/share/sandbox/kit/motd/kit.dockerfile
-rw-r--r-- 0/0             487 2026-09-29 04:06 usr/share/sandbox/kit/motd/kit.yaml
drwxr-xr-x 0/0               0 2026-09-29 04:09 usr/share/sandbox/kit/labtool
-rw-r--r-- 0/0             217 2026-09-29 04:09 usr/share/sandbox/kit/labtool/kit.dockerfile
-rw-r--r-- 0/0            1157 2026-09-29 04:09 usr/share/sandbox/kit/labtool/kit.yaml
-rw-r--r-- 0/0             100 2026-09-29 04:09 usr/share/sandbox/kit/labtool/labtool-context.md
drwxr-xr-x 0/0               0 2026-09-29 04:07 usr/share/sandbox/kit/labshell
-rw-r--r-- 0/0             547 2026-09-29 04:07 usr/share/sandbox/kit/labshell/kit.dockerfile
-rw-r--r-- 0/0            3167 2026-09-29 04:07 usr/share/sandbox/kit/labshell/kit.yaml
```

`crane export` flattens all layers, so the listing is the merged filesystem. The set's own staged `kit.yaml` is the merged descriptor re-serialized as YAML, with keys sorted alphabetically and four-space indentation. It doesn't keep the set's source text:

```console runnable
$ crane export --platform $P localhost:5000/lab/labteam:1.0.0 - | tar -xOf - usr/share/sandbox/kit/labteam/kit.yaml | head -n 60
args:
    lint_mode:
        default: check
        enum:
            - check
            - fix
capabilities:
    - config:
        runtime:
            allow:
                - deb.debian.org
                - api.example.com:443
                - packages.example.com:443
      type: com.docker.sandbox/network-policy@1
    - type: com.docker.sandbox/sbx@1
    - config:
        apiKey:
            inject:
                - domain: api.example.com
                  format: Bearer %s
                  header: Authorization
            name: LAB_API_KEY
            proxyManaged: true
        phase: runtime
        service: labapi
      description: Lab API access for labtool
      optional: true
      type: com.docker.sandbox/credential@1
    - config:
        cpu: 2
        memory: 4g
      type: com.docker.sandbox/resources@1
    - config:
        files:
            - content: ${{ kit.args.lint_mode }}
              path: /home/agent/.config/labtool/mode
      type: com.docker.sandbox/lifecycle@1
    - config:
        contentFile: /usr/share/sandbox/kit/labteam/context.md
        filename: AGENTS.md
      type: com.docker.sandbox/agent-context@1
description: The lab shell with labtool and the message of the day
displayName: Lab team
kind: workload
kits:
    - digest: sha256:bcbbb808a2b795e44c7ea1d7b0876b51baea55d2205861a64dc897e9ed113bb0
      ref: localhost:5000/lab/labshell:1.0.0
    - args:
        mode: ${{ kit.args.lint_mode }}
      digest: sha256:a57c6f327334f44a1f0f2fe1dfe3d96bc4b5c445222590fe5953194ecd0203f4
      ref: localhost:5000/lab/labtool:1.2.0
    - digest: sha256:994595b976cfa175c0ee6be22ffb29e284b6857f7386da7a2b1e95e9f0349026
      ref: localhost:5000/lab/motd:1.0.0
licenses:
    - MIT
provides:
    - labshell@1.0.0
    - deb/apt@3.0.3
    - deb/base-files@13.8
    - deb/base-passwd@3.6.7
```

The image config is labshell's, unchanged:

```console runnable
$ crane config --platform $P localhost:5000/lab/labteam:1.0.0 | jq .config
{
  "User": "agent",
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "BASH_ENV=/etc/sandbox-persistent.sh"
  ],
  "Entrypoint": [
    "bash"
  ],
  "Cmd": [
    "-l"
  ],
  "WorkingDir": "/home/agent/workspace",
  "ArgsEscaped": true
}
```

You saw it run in the mixins section: `hello world` from motd, labtool on the `PATH`, and four directories under `/usr/share/sandbox/kit`.

`kit-tck` judges a merged set like any kit, with one check skipped. Here it is on `setab`, a set built later in this section:

```console runnable
$ kit-tck validate localhost:5000/lab/setab:1.0.0
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/setab:1.0.0

linux/arm64
  warned
    ! index-annotations    index carries no vnd.docker.sandbox.kit.descriptor annotation; consumers
                           fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.schema-version annotation;
                           consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.capabilities annotation;
                           consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.built-by annotation; consumers
                           fall back to the platform manifest [SPEC-v3 §9.3]
  skipped
    – derived-provides     a merged set carries its kits' derived entries, which were read before
                           composition [SPEC-v3 §9.6]
  18 checks · 1 warned · 1 skipped · 16 passed

✓ conforms

specification
  SPEC-v3 §9.6   https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#96-derived-provides
  SPEC-v3 §9.3   https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#93-annotations
```

"A set does not re-derive" (from the spec), so `derived-provides` is skipped rather than run on the merged filesystem.

### Pin or re-export an argument

A component's create-phase argument must be answered in the set, one of two ways (from the docs):

```yaml
# pin: users of the set can't change it
kits:
  - ref: docker.io/my-org/linter-kit:1.0.0
    args:
      mode: check
```

```yaml
# re-export: users choose, within the same constraints
args:
  lint_mode:
    default: check
    enum: [check, fix]
kits:
  - ref: docker.io/my-org/linter-kit:1.0.0
    args:
      mode: ${{ kit.args.lint_mode }}
```

"Users can then pass `--kit-arg lint_mode=fix` when running the published set. They can change only arguments defined on the set, not other arguments on its components." (from the docs) And a build argument can't be answered by a set at all: "Arguments used to build a component, such as the tool version to install, are fixed in its published image. To change one, rebuild and publish the component, then update its reference in the set." (from the docs) labtool's `version` was a build argument, so labteam has labtool 1.2.0 and nothing a user passes changes that.

`pinned` is a mixin-only set that pins labtool's mode:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: set
version: "1.0.0"
kits:
  - ref: localhost:5000/lab/labtool:1.2.0
    args:
      mode: fix
  - ref: localhost:5000/lab/motd:1.0.0
```

```console runnable
$ crane manifest --platform $P localhost:5000/lab/pinned:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq "{kind, args, provides, kits, lifecycle: (.capabilities[]|select(.type|test(\"lifecycle\"))|.config)}"
{
  "kind": "mixin",
  "args": null,
  "provides": [
    "labtool@1.2.0",
    "motd@1.0.0"
  ],
  "kits": [
    {
      "ref": "localhost:5000/lab/labtool:1.2.0",
      "digest": "sha256:a57c6f327334f44a1f0f2fe1dfe3d96bc4b5c445222590fe5953194ecd0203f4",
      "args": {
        "mode": "fix"
      }
    },
    {
      "ref": "localhost:5000/lab/motd:1.0.0",
      "digest": "sha256:994595b976cfa175c0ee6be22ffb29e284b6857f7386da7a2b1e95e9f0349026"
    }
  ],
  "lifecycle": {
    "files": [
      {
        "content": "fix",
        "path": "/home/agent/.config/labtool/mode"
      }
    ]
  }
}
$ crane config --platform $P localhost:5000/lab/pinned:1.0.0 | jq .config
{
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  ]
}
```

No workload, so `kind: mixin`. No arguments are left (`args` is `null`, jq's value for a missing key). The literal went straight into the file's content: "A literal value is resolved away" (from the spec). No `provides` entries are derived, because derivation is for workloads. The config has only a `PATH`: a mixin's config is additive fields only. A user adds this set to a workload with `--kit`.

A re-export has to keep the component's contract. "A re-exported arg's declaration on the set **MUST** say at least what the Kit's said: required where the Kit required it, defaulted where the Kit defaulted it, its `enum` restated or narrowed, its `pattern` restated." (from the spec) The reason: "the Kit's own declaration is answered and gone, so the set's is the only one an installer can read." (from the spec) A set that re-exports `mode` with only a default:

```yaml
args:
  lint_mode:
    default: check
kits:
  - ref: localhost:5000/lab/labshell:1.0.0
  - ref: localhost:5000/lab/labtool:1.2.0
    args:
      mode: ${{ kit.args.lint_mode }}
```

```console runnable
$ docker buildx build -f bad/loose/loose.yaml bad/loose/
…
#6 [kit] localhost:5000/lab/labshell:1.0.0
#8 [kit] localhost:5000/lab/labtool:1.2.0
ERROR: failed to build: failed to solve: localhost:5000/lab/labtool:1.2.0: arg "mode" is re-exported as "lint_mode", which does not restate its enum [check fix]; the kit's declaration is answered and gone, so nothing would hold the value to that set
```

Two more re-exports fail for the same underlying reason: the reference has to survive into a field that can hold it. The lab's first labtool delivered its mode as an environment variable, `env: LABTOOL_MODE`. Re-exporting that failed:

```text
ERROR: failed to build: failed to solve: localhost:5000/lab/labtool:1.2.0: arg "mode" exports LABTOOL_MODE and is re-exported rather than pinned; the merged kit has nowhere to hold a variable whose value arrives at create, so give it a literal in kits[].args
```

That's why labtool now writes its mode to a lifecycle file: a file's `content` is text and can carry the reference. A number field can't. devtools, the mixin from the capabilities section, puts its `port` argument into `port@1`'s integer `container`:

```yaml
args:
  port:
    default: "3000"
    pattern: '^[0-9]+$'
kits:
  - ref: localhost:5000/lab/mini:1.0.0
  - ref: localhost:5000/lab/devtools:2.1.1
    args:
      port: ${{ kit.args.port }}
```

```console runnable
$ docker buildx build -q -f pinport/pinport.yaml pinport 2>&1 | sed -n "/^ERROR/,\$p"
ERROR: failed to build: failed to solve: merge: localhost:5000/lab/devtools:2.1.1: com.docker.sandbox/port@1 is still parameterized where the merge has to read it, and only a field that holds text can carry a reference this far; pin the arg in kits[].args instead of re-exporting it: capability com.docker.sandbox/port@1: json: cannot unmarshal string into Go struct field Port.container of type int
```

`-q` hides the progress output, and `sed -n "/^ERROR/,\$p"` prints from the first line starting `ERROR` to the end. The spec says the same: "A reference can only survive where the config field holds text, so a set pins rather than re-exports an arg its Kit reads as a number." (from the spec)

An argument you don't mention at all is frozen at its default. `devset` lists three kits with no `args:`:

```yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: set
version: "1.0.0"
kits:
  - ref: localhost:5000/lab/mini:1.0.0
  - ref: localhost:5000/lab/devtools:2.1.1
  - ref: localhost:5000/lab/lint:1.0.0
```

`lint` is the linter mixin from this lesson's task: `provides: ["lint@1.0.0"]`, a `mode` argument (default `check`), a runtime allow for `rules.example.com:443`, and a lifecycle file at `/home/agent/.config/lint/mode`. `devtools:2.1.1` is the version whose port file holds `port=${{ kit.args.port }}`, the fix from the arguments section. This is the set whose first build, with 2.1.0, failed there.

```console runnable
$ crane manifest --platform $P localhost:5000/lab/devset:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c "{kind, args, requires, integrates, conflicts, provides: [.provides[] | select(startswith(\"deb/\") | not)]}"
{"kind":"workload","args":null,"requires":null,"integrates":null,"conflicts":["podman"],"provides":["lint@1.0.0","mini@1.0.0","devtools@2.1.1"]}
$ crane manifest --platform $P localhost:5000/lab/devset:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c ".capabilities[] | select(.type|test(\"port|volume|lifecycle\")) | .config"
{"path":"/home/agent/.cache/devtools","size":"1g"}
{"container":8080,"name":"devserver"}
{"files":[{"content":"check","path":"/home/agent/.config/lint/mode"},{"content":"port=8080","mode":"0600","overwrite":false,"path":"/home/agent/.config/devtools/port"}],"install":[{"command":["sh","-c","chown 1000:1000 /home/agent/.cache/devtools"],"description":"Hand the fresh volume to the agent","user":"0"}],"startup":[{"background":true,"command":["sh","-c","devserver --port 8080 >/tmp/devserver.log 2>&1"]}]}
```

`jq -c` prints each result on one line. What happened:

- **`args` is `null`.** Nothing was re-exported, so every argument was answered with its default: `cache_size` became `1g`, `port` became the integer `8080` (a whole-value reference takes the value's type), and lint's `mode` became `check`.
- **`requires` and `integrates` are gone.** devtools required `mini >= 1.0.0, < 2.0.0` and integrated with `lint >= 1.0.0`. The set satisfies both itself, and "a Kit cannot satisfy its own requirement … so a retained one could never resolve" (from the spec).
- **`conflicts` stays.** `podman` isn't in the set, but a user could add it with `--kit`, so the refusal has to travel.
- **The lifecycle entries were concatenated**, lint's file before devtools'. devtools' install command was the string `chown 1000:1000 …`, and it's now the argv `["sh","-c","chown 1000:1000 …"]`: the merge writes the string form out as the shell call it stood for.

Two more merge rules show in its capabilities:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/devset:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c ".capabilities | map(.type)"
["com.docker.sandbox/network-policy@2","com.docker.sandbox/sbx@1","com.docker.sandbox/volume@1","com.docker.sandbox/port@1","com.docker.sandbox/credential@1","com.docker.sandbox/lifecycle@1","com.docker.sandbox/agent-context@1"]
$ crane manifest --platform $P localhost:5000/lab/devset:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c ".capabilities[] | select(.type|test(\"network\")) | .config"
{"install":{"allow":["registry.npmjs.org"]},"runtime":{"allow":["rules.example.com:443",{"hosts":["api.github.com"],"methods":["GET","HEAD"],"paths":["/repos/**"]}],"deny":["telemetry.example.com"]}}
```

lint declared `network-policy@1` and devtools `@2`. The output "states one version: `@2` when any of them uses it, with `@1` hosts joining as the unbounded entries they already are" (from the spec). `rules.example.com:443` is a plain string entry in the `@2` list, and devtools' bounded GitHub entry and its deny list are kept as they were.

### What a set refuses

A set is resolved at build, so a set that couldn't compose can't be published. "The build pulls the listed kits, checks their declared requirements, and combines their files and settings. It fails if a dependency is missing, two kits declare the same feature in `provides`, or more than one kit is a workload." (from the docs) Each case, from the lab (the composition tests used a copy of `mini` with an `agent-context@1` that names `AGENTS.md`):

**A requirement nothing provides.** `needsjq` is a declaration-only mixin with `requires: ["gojq >= 0.12.0"]`:

```console runnable
$ docker buildx build -f bad/missing/missing.yaml bad/missing/
…
#6 [kit] localhost:5000/lab/labshell:1.0.0
#8 [kit] localhost:5000/lab/needsjq:1.0.0
ERROR: failed to build: failed to solve: resolve: the kit set is not coherent:
  - localhost:5000/lab/needsjq:1.0.0 requires "gojq >= 0.12.0" but nothing in the set provides it; add a kit that provides com.docker.kit/gojq
```

`com.docker.kit/gojq` is the full name of `gojq`: a `provides` or `requires` name without a namespace lives in `com.docker.kit/`, just as `deb/` names live in their own. Resolution never fetches the missing kit for you. You add it.

**Two providers of one name**, here two versions of labtool:

```console runnable
$ docker buildx build -f bad/twotools/twotools.yaml bad/twotools/
…
#6 [kit] localhost:5000/lab/labshell:1.0.0
#8 [kit] localhost:5000/lab/labtool:1.2.0
#10 [kit] localhost:5000/lab/labtool:1.3.0
ERROR: failed to build: failed to solve: resolve: the kit set is not coherent:
  - capability "com.docker.kit/labtool" is provided by more than one kit: localhost:5000/lab/labtool:1.2.0 (1.2.0), localhost:5000/lab/labtool:1.3.0 (1.3.0); one name has one owner, so drop the redundant kit
  - credential (labapi, runtime) is declared by more than one kit: localhost:5000/lab/labtool:1.2.0, localhost:5000/lab/labtool:1.3.0; one credential, one owner
```

The second line is a separate rule: one credential, identified by service and phase, has one declaring kit.

**A conflict that's present.** `hatesmini` declares `conflicts: ["mini"]`:

```console runnable
$ docker buildx build -q -f conflictset/conflictset.yaml conflictset 2>&1 | sed -n '/^ERROR/,$p'
ERROR: failed to build: failed to solve: resolve: the kit set is not coherent:
  - localhost:5000/lab/hatesmini:1.0.0 conflicts with "mini", which localhost:5000/lab/mini:1.0.0 provides; the two cannot compose
```

**An integration the present provider doesn't meet.** `newlint` declares `integrates: ["lint >= 2.0.0"]`. With lint 1.0.0 in the set:

```console runnable
$ docker buildx build -q -f integset/integset.yaml integset 2>&1 | sed -n '/^ERROR/,$p'
ERROR: failed to build: failed to solve: resolve: the kit set is not coherent:
  - localhost:5000/lab/newlint:1.0.0 integrates with "lint >= 2.0.0" but the set only offers lint@1.0.0 (from localhost:5000/lab/lint:1.0.0); upgrade the provider or drop it from the set
$ docker buildx build -q -f integok/integok.yaml integok >/dev/null && echo built
built
```

`integok` is the same set without lint, and it builds. That's the difference between `integrates` and `requires`: an integration is only checked when its provider is present.

**Two workloads.** `mini2` is `mini` with `provides: ["mini2"]`:

```console runnable
$ docker buildx build -q -f twowl/twowl.yaml twowl 2>&1 | sed -n '/^ERROR/,$p'
ERROR: failed to build: failed to solve: resolve: the kit set is not coherent:
  - more than one workload kit: localhost:5000/lab/mini:1.0.0 and localhost:5000/lab/mini2:1.0.0 both declare kind: workload; a composition has exactly one base
  - capability "deb/apt" is provided by more than one kit: localhost:5000/lab/mini:1.0.0 (3.0.3), localhost:5000/lab/mini2:1.0.0 (3.0.3); one name has one owner, so drop the redundant kit
  - capability "deb/base-files" is provided by more than one kit: localhost:5000/lab/mini:1.0.0 (13.8), localhost:5000/lab/mini2:1.0.0 (13.8); one name has one owner, so drop the redundant kit
…
```

The frontend reports every problem, not the first, so the derived `deb/` names add one line per shared package. The first line is the real one.

Declarations that can only have one author fail at merge, after resolution:

```console runnable
$ docker buildx build -f res1/res1.yaml res1/
…
#6 [kit] localhost:5000/lab/labshell:1.0.0
ERROR: failed to build: failed to solve: merge: localhost:5000/lab/labshell:1.0.0 and the set descriptor both declare resources; it describes the whole sandbox, so it has one author
$ docker buildx build -q -f res2/res2.yaml res2 >/dev/null && echo built
built
```

`res1` asks for `{cpu: 4, memory: 8g}` on top of labshell's `{cpu: 2, memory: 4g}`. `res2` restates labshell's exact values and builds: "an identical restatement is the same ask" (from the spec). To change a workload's resources, publish a new workload, or let users pass `--cpus` and `--memory`.

```console runnable
$ docker buildx build -f ctxname/ctxname.yaml ctxname/
ERROR: failed to build: failed to solve: merge: localhost:5000/lab/mini:1.0.0 and the set descriptor both declare an agent-context filename; the profile belongs to the kit that owns the environment
$ docker buildx build -f samefile/samefile.yaml samefile/
ERROR: failed to build: failed to solve: merge: /home/agent/.config/lint/mode is written by two contributions (as /home/agent/.config/lint/mode and /home/agent/.config/lint/mode); one file has one author
```

`ctxname`'s set set `filename: CLAUDE.md` while mini already names `AGENTS.md`. `samefile`'s set wrote a lifecycle file at the path lint's own lifecycle file writes. To change a component's file, answer its argument instead.

### Files from two kits

Lifecycle files that collide are an error. Files in layers are not. "if two components include the same path, the file from the later image layer replaces the earlier one. The build orders layers by kit dependencies, so reordering `kits:` doesn't choose which file wins. Inspect the built image for unintended replacements. When you combine kits with `--kit` instead, Docker Sandboxes rejects files that collide when it creates the sandbox." (from the docs)

The lab built three mixins that each write `/usr/local/share/lab/who`: `mixa`, `mixb`, and `mixc` (which also declares `requires: ["mixa"]`). Then three sets on labshell:

```console runnable
$ cat setab/setab.yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: set
version: "1.0.0"
kits:
  - ref: localhost:5000/lab/labshell:1.0.0
  - ref: localhost:5000/lab/mixa:1.0.0
  - ref: localhost:5000/lab/mixb:1.0.0
$ for s in setab setba setca; do printf "%s: " $s; docker run --rm localhost:5000/lab/$s:1.0.0 -c "cat /usr/local/share/lab/who"; done
setab: from mixb
setba: from mixb
setca: from mixc
$ for s in setab setba setca; do printf "%s: " $s; crane manifest --platform $P localhost:5000/lab/$s:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c "[.kits[].ref | sub(\"localhost:5000/lab/\"; \"\")]"; done
setab: ["labshell:1.0.0","mixa:1.0.0","mixb:1.0.0"]
setba: ["labshell:1.0.0","mixb:1.0.0","mixa:1.0.0"]
setca: ["labshell:1.0.0","mixc:1.0.0","mixa:1.0.0"]
```

`setba` lists mixb first, and mixb still won: the list order didn't decide. In `setca`, mixc requires mixa, so mixa is applied first and mixc's file lands on top, even though the list names mixc first. The build succeeded every time, and `kit-tck` passed `setab` (the output above). The spec says why nothing caught it: the frontend "reaches neither the layer blobs nor a filesystem listing", so "A merged set is therefore judged for collisions where its layers can be read — from the published artifact." (from the spec) That's you, with `crane export … | tar -tvf -`, comparing paths across the components' layers. Better, give each kit its own paths, such as `/opt/<kit>/`.

### Digests and updates

A set records the digest each tag resolved to. It resolves again on every build:

```console runnable
$ crane digest localhost:5000/lab/mixa:1.0.0
sha256:16ee1d6166c12ad07861890668afd3611e1c777e0e424d6d88e45b33e9ac93c2
$ crane manifest --platform $P localhost:5000/lab/tagset:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c ".kits[1]"
{"ref":"localhost:5000/lab/mixa:1.0.0","digest":"sha256:16ee1d6166c12ad07861890668afd3611e1c777e0e424d6d88e45b33e9ac93c2"}
```

Then mixa was rebuilt with different content and pushed under the same tag, `1.0.0`, and the set was rebuilt as `tagset:1.0.1` from the same source:

```console runnable
$ crane digest localhost:5000/lab/mixa:1.0.0
sha256:5fb5416b6f18cfbb85c46d9ed1d04875e78c68b84c719949298dcd8c5570b10e
$ crane manifest --platform $P localhost:5000/lab/tagset:1.0.1 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | jq -c ".kits[1]"
{"ref":"localhost:5000/lab/mixa:1.0.0","digest":"sha256:5fb5416b6f18cfbb85c46d9ed1d04875e78c68b84c719949298dcd8c5570b10e"}
$ docker run --rm localhost:5000/lab/tagset:1.0.0 -c "cat /usr/local/share/lab/who"; docker run --rm localhost:5000/lab/tagset:1.0.1 -c "cat /usr/local/share/lab/who"
from mixa
from mixa, rebuilt
```

The published `tagset:1.0.0` kept the old content: "A published set keeps the files and settings it was built with, even if a component's tag later points to a different image." (from the docs) The rebuild picked up the moved tag without being asked. To stop that: "To use those same images when rebuilding, add a `digest` beside each `ref` in the source." (from the docs)

```console runnable
$ cat tagpin/tagpin.yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: set
version: "1.0.0"
kits:
  - ref: localhost:5000/lab/labshell:1.0.0
  - ref: localhost:5000/lab/mixa:1.0.0
    digest: sha256:16ee1d6166c12ad07861890668afd3611e1c777e0e424d6d88e45b33e9ac93c2
$ docker run --rm localhost:5000/lab/tagpin:1.0.0 -c "cat /usr/local/share/lab/who"
from mixa
```

The tag says `1.0.0`, which now means the rebuilt image, and the digest says the original. The digest won. It's fetched as `ref@digest`, so a digest the registry doesn't have is a plain "not found":

```console runnable
$ docker buildx build -f bad/wrongdigest/wrongdigest.yaml bad/wrongdigest/
…
#5 ERROR: localhost:5000/lab/labtool:1.2.0@sha256:0000000000000000000000000000000000000000000000000000000000000000: not found
------
 > resolve image config for docker-image://localhost:5000/lab/labtool:1.2.0@sha256:0000000000000000000000000000000000000000000000000000000000000000:
------
ERROR: failed to build: failed to solve: localhost:5000/lab/labtool:1.2.0@sha256:0000000000000000000000000000000000000000000000000000000000000000: not found
```

For users of the set: "Change the component's reference, rebuild the set, and publish another version. Create another sandbox to try the updated set. Existing sandboxes keep the kit configuration they were created with." (from the docs)

Hooks in a set run in dependency order, but "startup hooks run alongside the agent. The agent might start before those hooks finish. Use install hooks for setup that must finish during sandbox creation. For setup that must finish before every agent launch, use the workload's entrypoint." (from the docs)

```quiz
id: set-reexport
question: "A component declares `mode` with `default: check` and `enum: [check, fix]`. Your set declares `lint_mode` with only `default: check` and passes `mode: ${{ kit.args.lint_mode }}`. What happens at build?"
options:
  - text: "It fails: a re-export must restate the component's enum, because the component's declaration is gone after the merge"
    correct: true
  - text: "It builds, and the component still rejects bad values at create"
    why: "The component's declaration is answered at publish and gone. The set's is the only one left, so it must carry the enum."
  - text: "It builds, and lint_mode inherits the enum automatically"
    why: "Nothing is inherited. The set has to say it."
  - text: "It fails because a set can't pass arguments to its kits"
    why: "Sets pass arguments all the time, by pinning a literal or re-exporting a reference."
explain: "Restate `enum: [check, fix]` (or narrow it) on `lint_mode`, or pin `mode: check` as a literal."
```

```quiz
id: set-order
question: "Two mixins in a set both ship `/etc/tool.conf`. Neither requires the other. You want the second one's file. What do you do?"
options:
  - text: "Make the second mixin require the first, or better, give each mixin its own path"
    correct: true
  - text: "List the second mixin last in kits:"
    why: "The build orders layers by dependencies, not by the list. The lab's setab and setba both got mixb's file."
  - text: "Nothing: the build fails on the collision and tells you"
    why: "Layer collisions in a set aren't an error. The later layer silently replaces the earlier file."
  - text: "Run kit-tck, which flags colliding paths"
    why: "kit-tck 3.0.0-m.6 passed the lab's colliding set. Check the exported filesystem yourself."
explain: "`requires` puts the provider first, so the requirer's file lands on top. A path per kit avoids the question."
```

## Publish a kit

A kit is shared as an image in a registry or as source in Git. "Publishing an image saves others from building the kit themselves. Sharing the source lets them build it when they create a sandbox. Either way, `sbx` reads the kit's descriptor to configure the sandbox." (from the docs)

### Push it

The docs' publish command is the same `docker buildx build` you've been running, with a tag in your namespace and `--push` (from the docs):

```console
$ docker login
$ docker buildx build ./my-kit -f ./my-kit/my-kit.yaml \
    -t docker.io/<NAMESPACE>/my-kit:1.0.0 --push
```

- **`docker login`** stores the credentials. "Buildx uses your `docker login` credentials to push the image." (from the docs)
- **`./my-kit`** is the build context, the kit's directory. **`-f`** names the descriptor, and its `# syntax=` line chooses the kit frontend.
- **`<NAMESPACE>`** is "a Docker Hub namespace you can push to" (from the docs): your user name or an organization.

Three rules from the same page:

- **Push before you run it by reference.** "`sbx` pulls the published image. It can't use images stored only in your host's Docker image store." (from the docs) While you're developing, pass the source directory to `sbx` instead (`sbx run ./my-kit`). For a private repository, the sandbox needs registry credentials, which the configuration lesson set up.
- **Buildx, not `sbx kit push`.** "Use Buildx for v3 kits. The `sbx kit pack`, `push`, and `pull` commands are for v1 and v2 kits." (from the docs) The kits-v2 lesson packs a v2 kit.
- **A set is published the same way.** "The build fetches the published images listed in `kits:`, checks whether their declarations are compatible, and combines their files and settings into one image." (from the docs) The previous section did exactly that.

The lab pushes to the registry on the node. `-q` prints only the digest the build pushed:

```console runnable
$ docker buildx build -q -f labtool/labtool.yaml -t localhost:5000/lab/labtool:1.2.0 --push labtool/
sha256:8ed9a585283472d92776d85159541bbff62f3955decfa42c40f6c274ac5e894d
```

That digest isn't the image's. It belongs to an index.

### An index with one image in it

`crane digest` prints the digest of whatever the tag points at, and `crane manifest` prints that document:

```console runnable
$ crane digest localhost:5000/lab/labtool:1.2.0
sha256:8ed9a585283472d92776d85159541bbff62f3955decfa42c40f6c274ac5e894d
$ crane manifest localhost:5000/lab/labtool:1.2.0 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d",
      "size": 2672,
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:458312f12260ca325e7506682d1e6549e4999d11a78e252bf0098d180ef29b75",
      "size": 837,
      "annotations": {
        "vnd.docker.reference.digest": "sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d",
        "vnd.docker.reference.type": "attestation-manifest"
      },
      "platform": {
        "architecture": "unknown",
        "os": "unknown"
      }
    }
  ]
}
$ crane manifest localhost:5000/lab/labtool:1.2.0 | jq .annotations
null
```

- **`mediaType: …image.index.v1+json`**: the tag points at an OCI image index, a list of manifests. You met indexes in the multi-platform lessons.
- **The first entry** is the kit itself: an image manifest for `linux/arm64`, 2672 bytes, digest `c858a5a4…`.
- **The second entry** is an attestation manifest. Its `vnd.docker.reference.digest` names the image it describes, `c858a5a4…`, and `vnd.docker.reference.type` says what it is. Its platform is `unknown/unknown`, so nothing that picks an image by platform ever picks it. Buildx adds it by default: it holds the build's provenance, which a section below reads.
- **`.annotations` is `null`**: this index carries no annotations of its own. That matters for kit-tck's warnings, explained below.

So a single-platform kit is published as an index, because of the attestation. Tools that don't get told a platform choose one, and crane's default is `linux/amd64`. On this arm64 node, that fails:

```console runnable
$ crane config localhost:5000/lab/labtool:1.2.0 | jq .config
Error: fetching config: reading image "localhost:5000/lab/labtool:1.2.0": no child with platform linux/amd64 in index localhost:5000/lab/labtool:1.2.0
$ crane digest --platform $P localhost:5000/lab/labtool:1.2.0
sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d
```

That's why every `crane` command in this lesson passes `--platform $P`. On an amd64 node the first command would have worked, and it would fail the same way on a kit built only for arm64. `crane digest --platform` prints the image's own digest, `c858a5a4…`, the first entry above.

The two digests mean different things. `8ed9a585…` names the index, and it changes whenever anything in the index does, attestation included. `c858a5a4…` names the image. A set's `kits:` record holds the first kind: in the "Digests and updates" section, `crane digest` without `--platform` printed the same value the set recorded.

The tag moves later in this lesson, when the rebuild section pushes it again. To keep reading one image, the next commands name it by digest:

```console runnable
$ D=localhost:5000/lab/labtool@sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d
```

A digest reference needs no `--platform`: it names one manifest, not an index. The registry keeps it fetchable by digest after the tag has moved on.

### The kit's manifest

This is the document the spec says a consumer reads first. "Consumers recognize a v3 Kit by: a plain image manifest (no artifactType, image-config media type) carrying the descriptor annotation. Preflight is one manifest GET — the descriptor comes from the annotation, the runtime contract from the config blob; layers are never fetched until the runtime pulls the image itself." (from the spec)

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labtool:1.2.0 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:60cd76cf29409cb2bd7d3eb9127a6e548defb9950ce1ba357120b01e68e2c7ac",
    "size": 957
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:b495203fa9ca4805878231092bb95d47dfc1d2c643e9ef5c34c4df098fd67e42",
      "size": 243
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:a3fdeaf6c5d5ee54b411ae9699f7a0180b41589d2507b4c45d839debeade3271",
      "size": 286
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:80fb5ba1e035a4cc16695bf3d8ed90a43513aca84ad42f71e0e5f7ad7f798368",
      "size": 895
    }
  ],
  "annotations": {
    "org.opencontainers.image.description": "A one-script tool mixin for the course",
    "org.opencontainers.image.licenses": "MIT",
    "org.opencontainers.image.title": "Lab tool",
    "org.opencontainers.image.version": "1.2.0",
    "vnd.docker.sandbox.kit.built-by": "{\"name\":\"docker/sandbox-kit\",\"version\":\"3.0.0-m.6\",\"revision\":\"fbd51695117b1de52db2b2674019dd6b629ba0ba\"}",
    "vnd.docker.sandbox.kit.capabilities": "com.docker.sandbox/agent-context@1,com.docker.sandbox/credential@1,com.docker.sandbox/lifecycle@1,com.docker.sandbox/network-policy@1",
    "vnd.docker.sandbox.kit.descriptor": "{\"schemaVersion\":\"3\",\"displayName\":\"Lab tool\",\"description\":\"A one-script tool mixin for the course\",\"licenses\":[\"MIT\"],\"kind\":\"mixin\",\"provides\":[\"labtool@1.2.0\"],\"capabilities\":[{\"type\":\"com.docker.sandbox/network-policy@1\",\"config\":{\"runtime\":{\"allow\":[\"api.example.com:443\"]}}},{\"type\":\"com.docker.sandbox/credential@1\",\"optional\":true,\"config\":{\"apiKey\":{\"inject\":[{\"domain\":\"api.example.com\",\"format\":\"Bearer %s\",\"header\":\"Authorization\"}],\"name\":\"LAB_API_KEY\",\"proxyManaged\":true},\"phase\":\"runtime\",\"service\":\"labapi\"},\"description\":\"Lab API access for labtool\"},{\"type\":\"com.docker.sandbox/lifecycle@1\",\"config\":{\"files\":[{\"content\":\"${{ kit.args.mode }}\",\"path\":\"/home/agent/.config/labtool/mode\"}]}},{\"type\":\"com.docker.sandbox/agent-context@1\",\"config\":{\"contentFile\":\"/usr/share/sandbox/kit/labtool/labtool-context.md\"}}],\"args\":{\"mode\":{\"default\":\"check\",\"enum\":[\"check\",\"fix\"]},\"version\":{\"default\":\"1.2.0\",\"pattern\":\"^[0-9]+\\\\.[0-9]+\\\\.[0-9]+$\",\"buildArg\":\"LABTOOL_VERSION\"}}}",
    "vnd.docker.sandbox.kit.schema-version": "3"
  }
}
```

- **No `artifactType`**, and **`config.mediaType` is `…image.config.v1+json`**: an ordinary image, which is what makes it a v3 kit rather than an OCI artifact. (The kits-v2 lesson shows the older artifact format for contrast.)
- **`config`** points at a 957-byte config blob, read below.
- **`layers`** lists three gzipped tar layers, 243, 286 and 895 bytes.
- **`annotations`** holds eight string values: four `org.opencontainers.image.*` keys and four `vnd.docker.sandbox.kit.*` keys. Every value is a string, which is why the descriptor and `built-by` are JSON with escaped quotes.

Each layer comes from one build step. This loop lists the files in each blob (`crane blob` fetches a blob by digest, `tar -tzvf -` lists the gzipped tar from stdin, and `grep -v '/$'` drops the directory entries):

```console runnable
$ for d in $(crane manifest $D | jq -r '.layers[].digest'); do echo "$d"; crane blob localhost:5000/lab/labtool@$d | tar -tzvf - | grep -v '/$'; done
sha256:b495203fa9ca4805878231092bb95d47dfc1d2c643e9ef5c34c4df098fd67e42
-rwxr-xr-x 0/0             113 2026-09-29 05:11 usr/local/bin/labtool
sha256:a3fdeaf6c5d5ee54b411ae9699f7a0180b41589d2507b4c45d839debeade3271
-rw-r--r-- 0/0             100 2026-09-29 05:11 usr/share/sandbox/kit/labtool/labtool-context.md
sha256:80fb5ba1e035a4cc16695bf3d8ed90a43513aca84ad42f71e0e5f7ad7f798368
-rw-r--r-- 0/0             217 2026-09-29 05:11 usr/share/sandbox/kit/labtool/kit.dockerfile
-rw-r--r-- 0/0            1157 2026-09-29 05:11 usr/share/sandbox/kit/labtool/kit.yaml
```

| Layer | Holds | Made by |
| --- | --- | --- |
| `b495203fa9ca`, 243 bytes | the 113-byte `labtool` script, mode 755 | the recipe's `COPY --chmod=755` |
| `a3fdeaf6c5d5`, 286 bytes | the 100-byte guidance file | `[kit] stage guidance` |
| `80fb5ba1e035`, 895 bytes | the staged recipe and descriptor | `[kit] stage sources` |

Every file is owned by `0/0`, root, and every one is dated `05:11:47`, the time the build ran. Remember that date: it's why the digest moves in the rebuild section.

### The descriptor annotation

The two `-r` flags matter here: the first `jq -r` prints the annotation's string without quotes or escapes, and the second `jq` parses that string as JSON. This is labtool's published descriptor in full:

```console runnable
$ crane manifest $D | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq .
{
  "schemaVersion": "3",
  "displayName": "Lab tool",
  "description": "A one-script tool mixin for the course",
  "licenses": [
    "MIT"
  ],
  "kind": "mixin",
  "provides": [
    "labtool@1.2.0"
  ],
  "capabilities": [
    {
      "type": "com.docker.sandbox/network-policy@1",
      "config": {
        "runtime": {
          "allow": [
            "api.example.com:443"
          ]
        }
      }
    },
    {
      "type": "com.docker.sandbox/credential@1",
      "optional": true,
      "config": {
        "apiKey": {
          "inject": [
            {
              "domain": "api.example.com",
              "format": "Bearer %s",
              "header": "Authorization"
            }
          ],
          "name": "LAB_API_KEY",
          "proxyManaged": true
        },
        "phase": "runtime",
        "service": "labapi"
      },
      "description": "Lab API access for labtool"
    },
    {
      "type": "com.docker.sandbox/lifecycle@1",
      "config": {
        "files": [
          {
            "content": "${{ kit.args.mode }}",
            "path": "/home/agent/.config/labtool/mode"
          }
        ]
      }
    },
    {
      "type": "com.docker.sandbox/agent-context@1",
      "config": {
        "contentFile": "/usr/share/sandbox/kit/labtool/labtool-context.md"
      }
    }
  ],
  "args": {
    "mode": {
      "default": "check",
      "enum": [
        "check",
        "fix"
      ]
    },
    "version": {
      "default": "1.2.0",
      "pattern": "^[0-9]+\\.[0-9]+\\.[0-9]+$",
      "buildArg": "LABTOOL_VERSION"
    }
  }
}
$ crane manifest $D | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | wc -c
992
```

The spec states what publishing does to the source: "The frontend validates the authored descriptor, resolves build-phase args, and expands every `${{ kit.args.<name> }}` reference to a build-phase arg into the **published descriptor**. Create-phase references (in lifecycle hooks and file contents) legitimately remain. The published descriptor is what signatures cover, what the resolver and the gate judge, and what the lock records — one caller's substitution never rewrites it." (from the spec)

Compare it with `labtool.yaml` from the authoring section:

- **`provides`** was `labtool@${{ kit.args.version }}` and is now `labtool@1.2.0`: `version` has a `buildArg`, so it's a build-phase argument, expanded.
- **`content: "${{ kit.args.mode }}"`** is unchanged: `mode` is a create-phase argument. `sbx` fills it in for each sandbox.
- **`contentFile`** was `./labtool-context.md`, a path in the build context. Now it's `/usr/share/sandbox/kit/labtool/labtool-context.md`, where `#10 [kit] stage guidance` put the file in the image. The build context doesn't exist when a sandbox is created, so the path has to point into the image.
- **`args`** keeps both declarations, `pattern` and `enum` included. The `pattern`'s backslash shows as `\\.` because this is JSON.
- **The `# syntax=` line is gone.** JSON has no comments, and the frontend has done its job by now.
- **The order changed.** "`json.Marshal` of the decoded, expanded document" (from the spec) is how the annotation is made, and Go's `json.Marshal` writes a struct's fields in their declared order and a map's keys sorted. The top-level fields come out in the grammar's order, not yours:

```console runnable
$ crane manifest $D | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -r keys_unsorted[]
schemaVersion
displayName
description
licenses
kind
provides
capabilities
args
```

(`keys_unsorted` lists keys as stored. Plain `keys` would sort them.) The source started `schemaVersion`, `kind`, `displayName`. Inside a capability, `type`, `optional`, `config`, `description` is also a fixed order, which is why the credential's `description` moved below its `config`. The `config` objects are free-form maps, so their keys come out sorted: `apiKey`, `phase`, `service`, and `domain`, `format`, `header`. `args` is a map too: `mode` before `version`. Each argument's own fields are a struct again: `default`, `pattern`, `buildArg`.

The spec's reason for compact JSON: "JSON matches the manifest it rides in and is byte-deterministic. Consumers decode with a YAML parser (YAML accepts JSON), so YAML-valued annotations from Kits published before the switch keep decoding." (from the spec) The descriptor is 992 bytes as `wc -c` counts it, including the newline `jq -r` adds.

### The other three kit annotations

```console runnable
$ crane manifest $D | jq -r '.annotations["vnd.docker.sandbox.kit.capabilities"]' | tr , '\n'
com.docker.sandbox/agent-context@1
com.docker.sandbox/credential@1
com.docker.sandbox/lifecycle@1
com.docker.sandbox/network-policy@1
$ crane manifest $D | jq -r '.annotations["vnd.docker.sandbox.kit.built-by"]' | jq .
{
  "name": "docker/sandbox-kit",
  "version": "3.0.0-m.6",
  "revision": "fbd51695117b1de52db2b2674019dd6b629ba0ba"
}
```

- **`vnd.docker.sandbox.kit.schema-version`** is `"3"`: "The descriptor's `schemaVersion`, so tooling dispatches on the grammar version without parsing the descriptor. Always equal to the field inside." (from the spec)
- **`vnd.docker.sandbox.kit.capabilities`** lists the four types, sorted (`agent-context` first, though the descriptor lists it last). `tr , '\n'` puts one per line. The spec: "The requested capability types — deduplicated, sorted, comma-joined. An **index, never a second source**: existence checks and policy filters read one small canonical value; the descriptor stays authoritative. Omitted when the Kit requests nothing, so absence means 'none requested'." (from the spec) motd requests nothing, so motd has no capabilities annotation.
- **`vnd.docker.sandbox.kit.built-by`** names the frontend that built the kit. `fbd51695…` is the commit you saw in every build log's `#4` line, `sandbox-kit 3.0.0-m.6 (fbd51695)`. The spec draws the line: "It records the tool that produced the artifact, not the source the artifact was produced from" … "it answers 'what claims to have built this', never 'what is this allowed to do'. A consumer deciding whether to trust a build reads provenance, which is signed; this value is a label." (from the spec) "`version` is `dev` for a frontend no release stamped, and `revision` is omitted where the build recorded none. Absent on Kits published before this annotation existed, so readers tolerate it missing." (from the spec)

### The OCI annotations

The other four keys are for tools that know nothing about kits. "The frontend also derives the standard `org.opencontainers.image.*` annotations from the descriptor, so registry tooling that knows nothing about Kits displays a Kit's metadata" (from the spec):

| Annotation | Comes from |
| --- | --- |
| `org.opencontainers.image.title` | `displayName` |
| `org.opencontainers.image.description` | `description` |
| `org.opencontainers.image.authors` | `author` |
| `org.opencontainers.image.source` | `sourceUrl` |
| `org.opencontainers.image.licenses` | the `licenses` list, comma-joined |
| `org.opencontainers.image.version` | `version:`, or "the one version every versioned `provides` entry agrees on" |

labtool has no `version:` field. Its one `provides` entry is `labtool@1.2.0`, so the version is `1.2.0`. Built with `--build-arg version=1.3.0` (the next section), it followed:

```console runnable
$ crane manifest localhost:5000/lab/labtool:1.3.0 | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c .provides
["labtool@1.3.0"]
$ crane manifest localhost:5000/lab/labtool:1.3.0 | jq -r '.annotations["org.opencontainers.image.version"]'
1.3.0
```

(No `--platform` there: the 1.3.0 index carries the annotations itself, as that section shows.) If two versioned entries disagreed, "disagreement emits nothing — an ambiguous version is worse than none. Empty fields emit no key." (from the spec) labshell declares no licenses, so it has no `licenses` key:

```console runnable
$ crane manifest --platform $P localhost:5000/lab/labshell:1.0.0 | jq -r '.annotations | to_entries[] | select(.key|startswith("org.")) | "\(.key)=\(.value)"'
org.opencontainers.image.description=A plain Debian shell workload for the course
org.opencontainers.image.title=Lab shell
org.opencontainers.image.version=1.0.0
```

`to_entries` turns the object into `{key, value}` pairs, `select` keeps the `org.` ones, and the string template prints `key=value`.

Three standard keys are missing on purpose: "`created`, `revision`, and `base.*` are deliberately not emitted: a wall-clock stamp would break build reproducibility, and VCS state is the builder's knowledge (buildx provenance already records it), not the descriptor's. These carry the descriptor fields' authority — self-asserted display metadata, never trust inputs." (from the spec) kit-tck's `oci-annotations` check fails a kit that has any of the three, or a managed key whose value doesn't match what the descriptor derives.

### The config and the staged files

```console runnable
$ crane config $D | jq '{architecture, os, config, rootfs, history}'
{
  "architecture": "arm64",
  "os": "linux",
  "config": {
    "Env": [
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ],
    "WorkingDir": "/"
  },
  "rootfs": {
    "type": "layers",
    "diff_ids": [
      "sha256:e5028154f0c80c6827ed9be40889b70b3640a06c4be724a3d87e6f64c87a2ba2",
      "sha256:38ad35cfb574b274cda0fb6d9d71da83cb88b8eb79286f0beee8d6a4a83f42b7",
      "sha256:40d760a53ff35671ced73c9f08eb181be86cb284e07723739dc3bbc2a1e24d19"
    ]
  },
  "history": [
    {
      "created": "2026-09-29T05:11:47.195663884Z",
      "created_by": "[1/1] COPY --chmod=755 <<SCRIPT /usr/local/bin/labtool",
      "comment": "buildkit.exporter.image.v0"
    },
    {
      "created": "2026-09-29T05:11:47.254012967Z",
      "created_by": "[kit] stage guidance /usr/share/sandbox/kit/labtool/labtool-context.md",
      "comment": "buildkit.exporter.image.v0"
    },
    {
      "created": "2026-09-29T05:11:47.321692009Z",
      "created_by": "[kit] stage sources /usr/share/sandbox/kit/labtool",
      "comment": "buildkit.exporter.image.v0"
    }
  ]
}
```

- **`config`** is what any `FROM scratch` image gets, as the mixin section showed for motd. The recipe set nothing else.
- **`rootfs.diff_ids`** are the SHA-256 digests of the three layers **uncompressed**. The manifest's `layers[].digest` values are of the gzipped blobs, so the two lists never match. The OCI specs lesson took this apart.
- **`history`** has one entry per layer. `created_by` is the step's name from the build log, and `comment` is the exporter that wrote it. `created` is the build's clock time, to the nanosecond.

The staged descriptor, as a sandbox finds it under `/usr/share/sandbox/kit/labtool/`:

```console runnable
$ crane export $D - | tar -xOf - usr/share/sandbox/kit/labtool/kit.yaml
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
displayName: Lab tool
description: A one-script tool mixin for the course
licenses: [MIT]
args:
    version:
        default: "1.2.0"
        pattern: '^[0-9]+\.[0-9]+\.[0-9]+$'
        buildArg: LABTOOL_VERSION
    mode:
        default: check
        enum: [check, fix]
provides: ["labtool@1.2.0"]
capabilities:
    - type: com.docker.sandbox/network-policy@1
      config:
        runtime:
            allow: ['api.example.com:443']
    - type: com.docker.sandbox/credential@1
      optional: true
      description: Lab API access for labtool
      config:
        service: labapi
        phase: runtime
        apiKey:
            name: LAB_API_KEY
            proxyManaged: true
            inject:
                - {domain: api.example.com, header: Authorization, format: "Bearer %s"}
    - type: com.docker.sandbox/lifecycle@1
      config:
        files:
            - path: /home/agent/.config/labtool/mode
              content: "${{ kit.args.mode }}"
    - type: com.docker.sandbox/agent-context@1
      config:
        contentFile: /usr/share/sandbox/kit/labtool/labtool-context.md
```

This is YAML again, and closer to the source than the annotation: the `# syntax=` comment, your key order, your quoting and the flow lists (`[MIT]`, `{domain: …}`) are all kept. The same two changes were made (`labtool@1.2.0` and the absolute `contentFile`), and the file was written back with four-space indentation. The kits with nothing to rewrite were staged byte for byte: motd's kept its blank lines (the authoring section printed it), and the size-budget kit below has a 76465-byte source and a 76465-byte `kit.yaml`. kit-tck's `staged-sources` check decodes the staged file and the annotation and compares the documents, so formatting never fails it.

The recipe and the guidance are staged as written:

```console runnable
$ crane export $D - | tar -xOf - usr/share/sandbox/kit/labtool/kit.dockerfile
FROM scratch
ARG LABTOOL_VERSION
COPY --chmod=755 <<SCRIPT /usr/local/bin/labtool
#!/bin/sh
mode=\$(cat /home/agent/.config/labtool/mode 2>/dev/null || echo unset)
echo "labtool ${LABTOOL_VERSION} mode=\$mode"
SCRIPT
$ crane export $D - | tar -xOf - usr/share/sandbox/kit/labtool/labtool-context.md
Run `labtool` to check the project. Its mode, check or fix, is in
/home/agent/.config/labtool/mode.
```

`crane export` flattens every layer into one tar on stdout (`-`), and `tar -xOf - <path>` extracts one file to stdout. The recipe still has `${LABTOOL_VERSION}`: the value lives in the built script, not in the staged recipe.

This is what the spec means by "A published Kit is self-describing — inside any sandbox that composes it, the declarations and the recipe are readable in place" (from the spec), and the docs say where to look: "You can also inspect the descriptor inside the sandbox, under `/usr/share/sandbox/kit/<stem>/`." (from the docs)

### Run it with docker run

A kit is an image, so `docker run` accepts it. A mixin has nothing to run:

```console runnable
$ docker run --rm localhost:5000/lab/labtool:1.2.0
docker: Error response from daemon: no command specified

Run 'docker run --help' for more information
$ docker run --rm --entrypoint /usr/local/bin/labtool localhost:5000/lab/labtool:1.2.0
exec /usr/local/bin/labtool: no such file or directory
```

- **`no command specified`**, exit 125: the config has no `Entrypoint` and no `Cmd`, so the daemon refuses before creating anything. 125 is `docker run`'s own failure code.
- **`no such file or directory`**, exit 255: the script exists. What's missing is `/bin/sh`, the interpreter its first line names. The kernel reports a missing interpreter as a missing file, and a `FROM scratch` mixin has no shell. The overlay only works on top of a workload that has one.

A workload runs, "minus everything the descriptor declares (no confinement, no credentials, no hooks). Degradation, never breakage." (from the spec) You saw it on labteam: `labtool 1.2.0 mode=unset`, because no lifecycle hook wrote the mode file. The docs put it in one sentence: "Use `sbx` to run a workload with the settings and hooks declared in its kit descriptor. Running it with `docker run` uses only the image configuration, so those settings and hooks aren't applied." (from the docs)

### Two platforms

"To share the kit with people who use different machines, build for both supported Linux architectures" (from the docs):

```console
$ docker buildx build ./my-kit -f ./my-kit/my-kit.yaml \
    --platform linux/amd64,linux/arm64 \
    -t docker.io/<NAMESPACE>/my-kit:1.0.0 --push
```

labtool's recipe is `FROM scratch` and a `COPY`, with no `RUN`, so it builds for amd64 on this arm64 node without emulation. A recipe with `RUN` steps needs QEMU or a native node for the other architecture, as the multi-platform module showed. The docs' Claude Code mixin is one: its build stage has no `--platform=$BUILDPLATFORM`, so for the other architecture its `RUN` steps run under emulation. Since they only download a file, `FROM --platform=$BUILDPLATFORM debian:trixie-slim AS build` would run them natively and still pick the file by `TARGETARCH`. The lab built version 1.3.0 for both. These are the step lines and the export lines of the plain log:

```console runnable
$ docker buildx build --progress=plain -f labtool/labtool.yaml --build-arg version=1.3.0 --platform linux/amd64,linux/arm64 -t localhost:5000/lab/labtool:1.3.0 --push labtool/ 2>&1 | grep -E "^#[0-9]+ (\[|docker-image|exporting|pushing manifest)" | grep -v -E " (DONE [0-9.]+s|CACHED)$" | awk "!seen[\$0]++"
#1 [internal] load build definition from labtool.yaml
#3 docker-image://docker.io/docker/sandbox-kit:3@sha256:72f3dbc001c56941166d1c24077111a0e9708df981c9db58d7f503b02897bb02
#4 [internal] load kit descriptor labtool.yaml · sandbox-kit 3.0.0-m.6 (fbd51695)
#5 [internal] load guidance labtool-context.md
#6 [internal] load build definition from labtool.dockerfile
#7 [internal] load .dockerignore
#8 [internal] preparing inline document
#9 [1/1] COPY --chmod=755 <<SCRIPT /usr/local/bin/labtool
#10 [kit] stage guidance /usr/share/sandbox/kit/labtool/labtool-context.md
#11 [kit] stage sources /usr/share/sandbox/kit/labtool
#12 exporting to image
#12 exporting layers
#12 exporting layers done
#12 exporting manifest sha256:dc84220d4f0d070110413277776d9d15b72b1b7a753bc89a62bc61cd7da8cf9b done
#12 exporting config sha256:0e2aade8bfc918cd8acdd4cbd46d3491967f0ea7eacf93750dd221ee41899d5d done
#12 exporting attestation manifest sha256:171dfed15fce49d1fe175bc5e831c36bcd1477ab9c696275ed8bca6cd3affd65 0.0s done
#12 exporting manifest sha256:8274c4df117a40599686b1d7dcd408a8e90182158e63b1c0075a74f76e10dc6f done
#12 exporting config sha256:dd40c57fdba0aa598411a2f77f02643d59fb831bf311ed5c70aebf25b21f4bc6 done
#12 exporting attestation manifest sha256:049d8b7b7fe685ee645f261bf224f847472e1ec9c2cc6d19e3dac36ac6c06dc6 0.0s done
#12 exporting manifest list sha256:e393f661aefcbee5eb40e5dcfbef3cd73a95d184be91507eaa33396c49cd37d0
#12 exporting manifest list sha256:e393f661aefcbee5eb40e5dcfbef3cd73a95d184be91507eaa33396c49cd37d0 0.0s done
#12 pushing manifest for localhost:5000/lab/labtool:1.3.0@sha256:e393f661aefcbee5eb40e5dcfbef3cd73a95d184be91507eaa33396c49cd37d0
#12 pushing manifest for localhost:5000/lab/labtool:1.3.0@sha256:e393f661aefcbee5eb40e5dcfbef3cd73a95d184be91507eaa33396c49cd37d0 0.1s done
```

The filter: the first `grep` keeps step headers and export lines, the second drops the `DONE` and `CACHED` lines, and `awk '!seen[$0]++'` prints each distinct line once (the plain log repeats a header when a step prints more output).

- **`#9 [1/1] COPY` appears once**, with no platform in its name. In a multi-platform build a step that depends on the platform is shown once per platform, prefixed with it. A `COPY` into `scratch` is the same operation on both, so BuildKit ran it once.
- **`#12`** exports, per platform, a manifest, a config and an attestation manifest, then the **manifest list** (the index) that ties them together, and pushes it.

`docker buildx imagetools inspect` reads the pushed index:

```console runnable
$ docker buildx imagetools inspect localhost:5000/lab/labtool:1.3.0
Name:      localhost:5000/lab/labtool:1.3.0
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:18ca980ca09af557d4a7055d8e7cd848a13e211148cb2a237078da4ed3278889
           
Manifests: 
  Name:        localhost:5000/lab/labtool:1.3.0@sha256:dc84220d4f0d070110413277776d9d15b72b1b7a753bc89a62bc61cd7da8cf9b
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64
               
  Name:        localhost:5000/lab/labtool:1.3.0@sha256:8274c4df117a40599686b1d7dcd408a8e90182158e63b1c0075a74f76e10dc6f
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64
               
  Name:        localhost:5000/lab/labtool:1.3.0@sha256:7d5438b0db066d39051ece36b681cbb4cd62041900188dcdd3ad87af18162141
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations: 
    vnd.docker.reference.digest: sha256:dc84220d4f0d070110413277776d9d15b72b1b7a753bc89a62bc61cd7da8cf9b
    vnd.docker.reference.type:   attestation-manifest
               
  Name:        localhost:5000/lab/labtool:1.3.0@sha256:369b8418379e7757c8e4d90bd495142b637586322412e1dd991ceb0f41db61e9
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations: 
    vnd.docker.reference.digest: sha256:8274c4df117a40599686b1d7dcd408a8e90182158e63b1c0075a74f76e10dc6f
    vnd.docker.reference.type:   attestation-manifest
```

Four entries: two images and one attestation manifest for each, linked by `vnd.docker.reference.digest`. This was the first push of 1.3.0. The log above is from a second push of the same source: its two image manifests are the same, `dc84220d…` and `8274c4df…`, but its attestation manifests are new (`171dfed1…` and `049d8b7b…`), and so is its index, `e393f661…`. Provenance records when a build ran, so the index digest changes on every push even when the images don't.

What's the same across the two platforms, and what isn't:

```console runnable
$ for p in linux/amd64 linux/arm64; do crane manifest --platform $p localhost:5000/lab/labtool:1.3.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | sha256sum; done
3c5913577ed5b4c9c1dcb62234b1f6565c1f813d0b7f9259d02a66c3152b42d8  -
3c5913577ed5b4c9c1dcb62234b1f6565c1f813d0b7f9259d02a66c3152b42d8  -
$ for p in linux/amd64 linux/arm64; do crane config --platform $p localhost:5000/lab/labtool:1.3.0 | jq -c "{architecture, os}"; done
{"architecture":"amd64","os":"linux"}
{"architecture":"arm64","os":"linux"}
$ for p in linux/amd64 linux/arm64; do crane manifest --platform $p localhost:5000/lab/labtool:1.3.0 | jq -c "[.layers[].digest[7:19]]"; done
["ba77efba5dda","101679e742f0","7795da6e2b23"]
["ba77efba5dda","101679e742f0","7795da6e2b23"]
```

- **The descriptor is identical**, byte for byte: the same SHA-256.
- **The configs differ**, at least in `architecture`. That's enough to make the two manifests different documents with different digests.
- **The layers are identical.** A script, a text file and the staged sources don't depend on the CPU. (`.digest[7:19]` skips `sha256:` and keeps 12 hex digits.)

This index carries the kit annotations, unlike 1.2.0's:

```console runnable
$ crane manifest localhost:5000/lab/labtool:1.3.0 | jq "{mediaType, manifests: [.manifests[] | {platform: \"\(.platform.os)/\(.platform.architecture)\", type: .annotations[\"vnd.docker.reference.type\"]}], annotations: (.annotations // {} | keys)}"
{
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "platform": "linux/amd64",
      "type": null
    },
    {
      "platform": "linux/arm64",
      "type": null
    },
    {
      "platform": "unknown/unknown",
      "type": "attestation-manifest"
    },
    {
      "platform": "unknown/unknown",
      "type": "attestation-manifest"
    }
  ],
  "annotations": [
    "org.opencontainers.image.description",
    "org.opencontainers.image.licenses",
    "org.opencontainers.image.title",
    "org.opencontainers.image.version",
    "vnd.docker.sandbox.kit.built-by",
    "vnd.docker.sandbox.kit.capabilities",
    "vnd.docker.sandbox.kit.descriptor",
    "vnd.docker.sandbox.kit.schema-version"
  ]
}
$ kit-tck validate localhost:5000/lab/labtool:1.3.0
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/labtool:1.3.0

linux/amd64, linux/arm64
  18 checks · 18 passed

✓ conforms
```

`.annotations // {}` substitutes an empty object when there are none, so `keys` never fails on `null`. And kit-tck checked both images, passed all 18 checks on each, and reported them together on one line.

### Why a single-platform kit gets four warnings

Every single-platform kit in this lesson drew four `index-annotations` warnings. The spec says the frontend "promotes all four onto the image index whenever the export produces one (multi-platform builds, single-platform builds with attestation manifests)" (from the spec). Frontend 3.0.0-m.6 did it for the two-platform 1.3.0 and not for the single-platform 1.2.0, whose index annotations were `null`.

kit-tck's `index-annotations` check compares the index with the platform manifests, key by key:

| On the index | On the manifest | Result |
| --- | --- | --- |
| yes | yes, equal | pass |
| no | yes | warning |
| yes | no | failure |
| yes | yes, different | failure |
| there's no index | | nothing to check |

It's a warning because readers don't depend on the index: "Index annotations are an optimization, not the contract: a multi-node builder merges per-node results into a fresh index client-side, dissolving the per-node annotations. Consumers **MUST** fall back to a platform manifest when index annotations are absent." (from the spec) motd drew three warnings, not four: it requests no capabilities, so there's no capabilities annotation on its manifest to miss on the index.

Docker's own kits show both cases:

```console runnable
$ for k in docker.io/docker/sbx-kit-codex:0.155.1 docker.io/docker/sbx-kit-shell:1.0.0; do echo "== $k"; crane manifest $k | jq -c '{mediaType, n: (.manifests|length), plats: [.manifests[]?|"\(.platform.os)/\(.platform.architecture)"], ann: (.annotations // {} | keys)}'; done
== docker.io/docker/sbx-kit-codex:0.155.1
{"mediaType":"application/vnd.oci.image.index.v1+json","n":4,"plats":["linux/amd64","unknown/unknown","linux/arm64","unknown/unknown"],"ann":[]}
== docker.io/docker/sbx-kit-shell:1.0.0
{"mediaType":"application/vnd.oci.image.index.v1+json","n":4,"plats":["linux/amd64","linux/arm64","unknown/unknown","unknown/unknown"],"ann":["org.opencontainers.image.authors","org.opencontainers.image.description","org.opencontainers.image.source","org.opencontainers.image.title","org.opencontainers.image.version","vnd.docker.sandbox.kit.capabilities","vnd.docker.sandbox.kit.descriptor","vnd.docker.sandbox.kit.schema-version"]}
```

The shell kit's index has the annotations (no `built-by`: it predates that annotation). The Codex kit's has none, and its entries alternate image, attestation, image, attestation, the order you get when two single-platform results are merged into one index, which fits the spec's multi-node case. Either way, `sbx` reads the platform manifest.

So there are three ways to publish with no index warnings: build both platforms, which you should do anyway; turn off the attestation so there's no index (next section); or accept the warning, which changes nothing for `sbx`.

### The provenance attestation

The attestation manifest from the 1.2.0 index, fetched by its digest:

```console runnable
$ A=$(crane manifest localhost:5000/lab/labtool:1.2.0 | jq -r ".manifests[] | select(.annotations[\"vnd.docker.reference.type\"]==\"attestation-manifest\") | .digest"); crane manifest localhost:5000/lab/labtool:1.2.0@$A | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.attestation.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.in-toto+json",
      "digest": "sha256:7d51b967fdd5d648087e5d74282ef8bd001958d5050f5edeff0d0aa275f43a1d",
      "size": 1135,
      "annotations": {
        "in-toto.io/predicate-type": "https://slsa.dev/provenance/v1"
      }
    }
  ],
  "subject": {
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "digest": "sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d",
    "size": 2672
  }
}
$ crane blob localhost:5000/lab/labtool@sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a; echo; echo e30= | base64 -d; echo
{}
{}
```

- **`select(…)`** picks the index entry whose reference type is `attestation-manifest`, and `$A` holds its digest. `tag@digest` fetches that manifest.
- **`artifactType`** is set: this is an OCI artifact, not an image, the opposite of the kit's manifest.
- **`config`** is the OCI **empty descriptor**: a 2-byte blob holding `{}`. `data` carries the same bytes inline, base64-encoded (`e30=`), so a reader needn't fetch them. The spec rejected this pattern for content-free mixins because "it is the artifact pattern, and an empty-JSON blob under an image-config manifest is not a filesystem layer" (from the spec).
- **The one layer** is an in-toto statement, 1135 bytes, whose annotation says its predicate is SLSA provenance v1.
- **`subject`** points at the kit's manifest, `c858a5a4…`.

The statement itself, read the same way (this copy was fetched after one more push of the same source with `--no-cache`, from the rebuild section below; that push produced the same image, `c858a5a4…`, and a new attestation):

```console runnable
$ A=$(crane manifest localhost:5000/lab/labtool:1.2.0 | jq -r ".manifests[] | select(.annotations[\"vnd.docker.reference.type\"]==\"attestation-manifest\") | .digest"); L=$(crane manifest localhost:5000/lab/labtool:1.2.0@$A | jq -r ".layers[0].digest"); crane blob localhost:5000/lab/labtool@$L | jq .
{
  "_type": "https://in-toto.io/Statement/v1",
  "predicateType": "https://slsa.dev/provenance/v1",
  "subject": [
    {
      "name": "pkg:docker/localhost%3A5000/lab/labtool@1.2.0?platform=linux%2Farm64",
      "digest": {
        "sha256": "c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d"
      }
    }
  ],
  "predicate": {
    "buildDefinition": {
      "buildType": "https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md",
      "resolvedDependencies": [
        {
          "uri": "pkg:docker/docker/sandbox-kit@3",
          "digest": {
            "sha256": "72f3dbc001c56941166d1c24077111a0e9708df981c9db58d7f503b02897bb02"
          }
        }
      ],
      "externalParameters": {
        "configSource": {
          "path": "labtool.yaml"
        },
        "request": {
          "frontend": "gateway.v0",
          "args": {
            "cmdline": "docker/sandbox-kit:3",
            "no-cache": "",
            "source": "docker/sandbox-kit:3"
          },
          "locals": [
            {
              "name": "context"
            },
            {
              "name": "dockerfile"
            }
          ],
          "root": {
            "configSource": {
              "path": "labtool.yaml"
            },
            "request": {
              "args": {
                "no-cache": ""
              }
            }
          },
          "compatibilityVersion": 30
        }
      },
      "internalParameters": {
        "builderPlatform": "linux/arm64"
      }
    },
    "runDetails": {
      "builder": {
        "id": ""
      },
      "metadata": {
        "invocationId": "kbm73zgs5od197gckeocfvbr9",
        "startedOn": "2026-09-29T05:11:50.784949011Z",
        "finishedOn": "2026-09-29T05:11:51.229010927Z",
        "buildkit_metadata": {},
        "buildkit_completeness": {
          "request": true,
          "resolvedDependencies": false
        }
      }
    }
  }
}
```

- **`subject`** names the image as a package URL: `%3A` is `:` and `%2F` is `/`, URL-encoded. The digest is the kit's manifest.
- **`resolvedDependencies`** lists one input: `docker/sandbox-kit:3` at `72f3dbc0…`, the digest the build log printed at step `#3`. Your `# syntax=` line resolved to that exact frontend image.
- **`configSource.path`** is `labtool.yaml`, the file `-f` named.
- **`request.frontend: gateway.v0`** is BuildKit's gateway frontend, the one that runs a frontend from an image. `cmdline` and `source` name that image. `locals` are the two local directories buildx sent, the context and the directory holding the descriptor.
- **`no-cache: ""`** is the `--no-cache` flag of the push that wrote this statement. `root` repeats the request as the client made it.
- **`compatibilityVersion: 30`** "pins digest-affecting image assembly behavior for the `image` and `oci` exporters", and "`30` is the current compatibility version" (from the BuildKit docs).
- **`builder.id`** is empty. The provenance lesson set it with `--provenance=mode=min,builder-id=URL`.
- **`startedOn`/`finishedOn`** show a build of under half a second, and `invocationId` is unique to the build. These are why each push's attestation, and so its index, has a new digest.
- **`buildkit_completeness.resolvedDependencies: false`**: BuildKit doesn't claim the dependency list is complete. The local context, for one, isn't in it.

This is `mode=min`, Buildx's default. It doesn't record build argument values, so 1.3.0's statements don't say `version=1.3.0`. `imagetools inspect` reads the statement for each platform:

```console runnable
$ docker buildx imagetools inspect localhost:5000/lab/labtool:1.3.0 --format "{{json .Provenance}}" | jq -c "keys, (.[\"linux/arm64\"].SLSA.buildDefinition.externalParameters.request.args)"
["linux/amd64","linux/arm64"]
{"cmdline":"docker/sandbox-kit:3","source":"docker/sandbox-kit:3"}
```

The Provenance attestations lesson compares `mode=min` with `mode=max`, which records the values, the build steps and more.

Turn the attestation off and the index goes away:

```console runnable
$ docker buildx build -q --provenance=false -f labtool/labtool.yaml -t localhost:5000/lab/labtool:noprov --push labtool/ >/dev/null && crane manifest localhost:5000/lab/labtool:noprov | jq "{mediaType, layers: (.layers|length), annotations: (.annotations|keys)}"
{
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "layers": 3,
  "annotations": [
    "org.opencontainers.image.description",
    "org.opencontainers.image.licenses",
    "org.opencontainers.image.title",
    "org.opencontainers.image.version",
    "vnd.docker.sandbox.kit.built-by",
    "vnd.docker.sandbox.kit.capabilities",
    "vnd.docker.sandbox.kit.descriptor",
    "vnd.docker.sandbox.kit.schema-version"
  ]
}
$ kit-tck validate localhost:5000/lab/labtool:noprov
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/labtool:noprov

  18 checks · 18 passed

✓ conforms
```

The tag now points straight at an image manifest, and kit-tck prints no platform line and no warning. The cost is the provenance record. Keep it for anything you publish: a clean kit-tck report isn't worth losing the record of how the kit was built.

`sbx` has its own provenance command, from the v2 format: "Provenance is attached by `sbx kit push` as an OCI referrer of the kit manifest. It records the kit's content digests, the sandbox image its spec declares, and the source git commit the kit was pushed from." (from the help) It doesn't read BuildKit's attestation manifests. Docker's shell kit has two of those (its `unknown/unknown` entries above), yet:

```console runnable
$ sbx kit provenance docker.io/docker/sbx-kit-shell:1.0.0 | head -n 40
error: no provenance attached to docker.io/docker/sbx-kit-shell:1.0.0
```

To read a v3 kit's provenance, use `imagetools inspect --format "{{json .Provenance}}"` or the `crane` commands above.

### Rebuild it and get the same digest

The spec makes a claim about `built-by`: "It is deterministic, which is what `created` is not — the same frontend and the same descriptor give the same bytes, so a Kit keeps its digest across rebuilds and only moves when the frontend does." (from the spec) The lab rebuilt labtool 1.2.0 from the same source with the same frontend, three ways:

```console runnable
$ crane digest --platform $P localhost:5000/lab/labtool:1.2.0
sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d
$ docker buildx build -q -f labtool/labtool.yaml -t localhost:5000/lab/labtool:1.2.0 --push labtool/ >/dev/null; crane digest --platform $P localhost:5000/lab/labtool:1.2.0
sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d
$ docker buildx build -q --no-cache -f labtool/labtool.yaml -t localhost:5000/lab/labtool:1.2.0 --push labtool/ >/dev/null; crane digest --platform $P localhost:5000/lab/labtool:1.2.0
sha256:c858a5a4df7dec097a5f2b06d734075da1fb4478730122af332171291d1f9e5d
$ docker builder prune -af >/dev/null; docker buildx build -q -f labtool/labtool.yaml -t localhost:5000/lab/labtool:1.2.0 --push labtool/ >/dev/null; crane digest --platform $P localhost:5000/lab/labtool:1.2.0
sha256:9e1c2e4667529507248bda35e6c4f2873b4e6308b7268ce5347c85c2dd480c6e
$ crane export --platform $P localhost:5000/lab/labtool:1.2.0 - | tar -tvf - | grep bin/labtool
-rwxr-xr-x 0/0             113 2026-09-29 05:12 usr/local/bin/labtool
```

- **A plain rebuild** kept `c858a5a4…`: every step came from the build cache, so every byte was the same.
- **`--no-cache`** kept it too. The provenance above shows the flag reached the frontend, yet the image came out byte for byte the same, still dated 05:11:47.
- **After `docker builder prune -af`**, which empties the build cache (`-a` all of it, `-f` without asking), the steps ran again. The file is now dated `05:12:53`, and the digest is new: `9e1c2e46…`.

So the claim holds while the cache does. Without it, the time of the build is in the layers and the config. The standard fix is `SOURCE_DATE_EPOCH`: "a standardized environment variable for instructing build tools to produce a reproducible output. Setting the environment variable for a build makes the timestamps in the image index, config, and file metadata reflect the specified Unix time." (from the docs) The Dockerfile reference lists it among BuildKit's built-in build arguments: "Set the Unix timestamp for created image and layers" (from the docs). File times take one more option: "To apply the build arg value to the timestamps of the files inside the image, specify `rewrite-timestamp=true` as an image exporter option" (from the BuildKit docs).

```console runnable
$ for t in a b; do docker buildx build -q --no-cache --build-arg SOURCE_DATE_EPOCH=0 --output type=registry,name=localhost:5000/lab/repro:$t,rewrite-timestamp=true -f labtool/labtool.yaml labtool/ >/dev/null; crane digest --platform $P localhost:5000/lab/repro:$t; done
sha256:48cdea79d3efd434b80b0763a270cffbab3f4826203439a70d836eea58056cdb
sha256:48cdea79d3efd434b80b0763a270cffbab3f4826203439a70d836eea58056cdb
$ crane export --platform $P localhost:5000/lab/repro:a - | tar -tvf - | head -n 3
drwxr-xr-x 0/0               0 1970-01-01 00:00 usr
drwxr-xr-x 0/0               0 1970-01-01 00:00 usr/share
drwxr-xr-x 0/0               0 1970-01-01 00:00 usr/share/sandbox
$ docker builder prune -af >/dev/null; docker buildx build -q --build-arg SOURCE_DATE_EPOCH=0 --output type=registry,name=localhost:5000/lab/repro:c,rewrite-timestamp=true -f labtool/labtool.yaml labtool/ >/dev/null; crane digest --platform $P localhost:5000/lab/repro:c
sha256:48cdea79d3efd434b80b0763a270cffbab3f4826203439a70d836eea58056cdb
```

- **`--build-arg SOURCE_DATE_EPOCH=0`** sets the time to 0, the Unix epoch. The kit frontend passed it on to the recipe's build.
- **`--output type=registry,name=…,rewrite-timestamp=true`** is the long form of `-t … --push`: `type=registry` exports an image and pushes it, `name` is the tag, and `rewrite-timestamp=true` resets every file's time to the epoch value.
- **Every file is dated `1970-01-01 00:00:00`**, and three builds gave `48cdea79…`, the third after emptying the cache.

In CI, set it to the commit's time with `git log -1 --pretty=%ct`, as the docs' GitHub Actions example does, so the date means something. "Docker Buildx (>= 0.10) automatically propagate the `$SOURCE_DATE_EPOCH` environment value from the client host to the `SOURCE_DATE_EPOCH` build arg" (from the BuildKit docs), so exporting the variable works as well as `--build-arg`. The image digest is now a function of the source. The index still isn't, because the attestation records the build's time.

### The size budget

The descriptor rides inside the manifest, and "manifests meet practical registry ceilings (~4 MB). The grammar exiles bulk by construction — guidance bodies stage into layers, content lives in layers — and the frontend enforces a budget: a warning above 64 KiB, an error above 512 KiB." (from the spec)

Real descriptors are far below it: labtool's is 992 bytes, labshell's (with 114 derived `provides`) is 3207, and Docker's Codex kit, with 416 `provides` entries, is 15123. To find the edges, the lab generated mixins with one long `allow` list:

```console runnable
$ wc -c net2800/net2800.yaml net3400/net3400.yaml net26000/net26000.yaml
    86980 net2800/net2800.yaml
   105580 net3400/net3400.yaml
   806180 net26000/net26000.yaml
   998740 total
$ sed -n "9,11p;\$p" net3400/net3400.yaml
        allow:
          - h00001.example.com
          - h00002.example.com
          - h03400.example.com
```

Each is a 180-byte header (the syntax line, `schemaVersion`, `kind: mixin`, `version: "1.0.0"`, and a `network-policy@1` capability down to `allow:`) and then 2800, 3400 or 26000 host lines written by `awk 'BEGIN{for(i=1;i<=n;i++) printf "          - h%05d.example.com\n", i}'`. `sed -n "9,11p;\$p"` prints lines 9 to 11 and the last line.

```console runnable
$ docker buildx build --progress=plain -f net2800/net2800.yaml -t localhost:5000/lab/net2800:1.0.0 --push net2800/ > net2800.log 2>&1; grep -i -c warn net2800.log; grep -i warn net2800.log | head -n 3
0
$ crane manifest --platform $P localhost:5000/lab/net2800:1.0.0 | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | wc -c
58952
$ docker buildx build --progress=plain -f net3400/net3400.yaml -t localhost:5000/lab/net3400:1.0.0 --push net3400/ > net3400.log 2>&1; grep -i -c warn net3400.log; grep -i warn net3400.log | head -n 3
0
$ crane manifest --platform $P localhost:5000/lab/net3400:1.0.0 | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | wc -c
71552
$ docker buildx build --progress=rawjson -f net3400/net3400.yaml net3400/ 2>&1 | grep -o "\"warnings\":\[[^]]*" | cut -c1-300 | head -n 3; echo "(end of warnings)"
(end of warnings)
$ docker buildx build -q -f net26000/net26000.yaml net26000/ 2>&1 | grep -E "^ERROR" | cut -c1-300
ERROR: failed to build: failed to solve: descriptor is 806180 bytes, over the 524288 byte budget; move bulk into layers
```

- **The published descriptor is smaller than the source.** Each YAML host line is 31 bytes (10 spaces, `- `, 18 characters, a newline), and each JSON entry is 21 (`"h00001.example.com",`). 2800 × 21 plus the rest is 58952.
- **net3400's descriptor is 71552 bytes**, over 64 KiB (65536), and so is its source. `grep -c` counted no line containing "warn" in the plain log. `--progress=rawjson` prints BuildKit's raw status stream, where build warnings travel in a `warnings` array, and there was none. Frontend 3.0.0-m.6 gave no warning.
- **net26000 fails**, and the number in the error, 806180, is the size of the source file, not of the JSON it would have published. The budget is measured on what you wrote. 524288 bytes is 512 KiB.

The spec's escape route is layers. A long `agent-context@1` guidance written inline stays in the descriptor. The lab's `inline` kit has 70000 characters of text in `content` (700 lines of 100 `a`s):

```console runnable
$ crane manifest --platform $P localhost:5000/lab/inline:1.0.0 | jq -r ".annotations[\"vnd.docker.sandbox.kit.descriptor\"]" | wc -c
71540
$ crane manifest --platform $P localhost:5000/lab/inline:1.0.0 | wc -c
73146
$ crane export --platform $P localhost:5000/lab/inline:1.0.0 - | tar -tvf - | grep -v "/$"
drwxr-xr-x 0/0               0 2026-09-29 05:11 usr
drwxr-xr-x 0/0               0 2026-09-29 05:11 usr/share
drwxr-xr-x 0/0               0 2026-09-29 05:11 usr/share/sandbox
drwxr-xr-x 0/0               0 2026-09-29 05:11 usr/share/sandbox/kit
drwxr-xr-x 0/0               0 2026-09-29 05:11 usr/share/sandbox/kit/inline
-rw-r--r-- 0/0           76465 2026-09-29 05:11 usr/share/sandbox/kit/inline/kit.yaml
```

The whole text is in the annotation, so the manifest is 73146 bytes and every preflight downloads it. (`grep -v "/$"` didn't drop the directories this time: `crane export` writes directory names without the trailing slash that the layer blobs have.) With `contentFile`, as labtool does, the guidance goes into its own layer (`a3fdeaf6c5d5`, above) and the descriptor holds only its path. Use `contentFile` for anything longer than a few lines.

### Sign it

A published image can be signed. "These commands use Sigstore signatures, which are compatible with Cosign." (from the docs)

```console
$ sbx kit sign docker.io/<NAMESPACE>/my-kit:1.0.0
$ sbx kit verify docker.io/<NAMESPACE>/my-kit:1.0.0 \
    --certificate-identity <SIGNER_IDENTITY> \
    --certificate-oidc-issuer <ISSUER_URL>
```

"The example signs without a key, so verification needs the signer's certificate identity and OpenID Connect issuer. To sign with a key instead, pass `--key cosign.key` to `sign` and `--key cosign.pub` to `verify`." (from the docs) And the limit: "V3 kits shared as source directories or Git references can't be signed. If you need signatures, publish and sign an OCI image." (from the docs) Keyless signing opens a browser to log in to an identity provider. The kits-v2 lesson signs a v2 kit with a key instead, verifies it, breaks the signature and turns on `kit.requireSignature`: the same `--key` flags.

Sharing source instead of an image is one line: commit the kit's directory and hand out "`git+https://github.com/<ORG>/<REPOSITORY>.git#ref=<COMMIT>&dir=my-kit`" (from the docs). "When someone creates a sandbox from that reference, `sbx` builds the kit from the selected commit." (from the docs) A commit hash in `ref` makes it exact, the way a digest does for an image.

```quiz
id: kit-index-platform
question: "On an arm64 laptop you run `crane config localhost:5000/lab/labtool:1.2.0`, for a kit built without `--platform`, and get `no child with platform linux/amd64 in index`. Why?"
options:
  - text: "The tag points at an index (the build added an attestation manifest), and crane picked linux/amd64 because it wasn't told a platform"
    correct: true
  - text: "The kit is broken: a single-platform kit must be a plain manifest"
    why: "The default provenance attestation makes an index even for one platform. kit-tck passes it."
  - text: "Kits can only be read with kit-tck, not crane"
    why: "A kit is an ordinary OCI image. crane reads it fine with `--platform linux/arm64`."
  - text: "The registry dropped the arm64 manifest"
    why: "`crane manifest` on the tag listed the arm64 manifest. crane just didn't ask for it."
explain: "Pass `--platform linux/arm64`, or name the image by its manifest digest. On an amd64 machine the same command would work, and fail on an arm64-only kit."
```

```quiz
id: kit-same-digest
question: "You rebuild a kit from unchanged source on a fresh CI runner with the same frontend version, and the platform manifest digest differs from last week's. What's the usual cause, and the fix?"
options:
  - text: "The layers' file times and the config's history times are the build's clock; set SOURCE_DATE_EPOCH and rewrite-timestamp=true"
    correct: true
  - text: "The built-by annotation changed; pin the frontend"
    why: "Same frontend version, same built-by. The lab's digest moved with the frontend unchanged, after the cache was emptied."
  - text: "The attestation manifest changed; turn off provenance"
    why: "The attestation changes the index digest, not the platform manifest's. Keep provenance."
  - text: "Nothing: kit digests are random"
    why: "With SOURCE_DATE_EPOCH=0 and rewrite-timestamp=true, three builds, one after an emptied cache, gave the same digest."
explain: "A warm cache hides the problem because it reuses the old layers. A fresh runner has no cache."
```

## Check a kit with kit-tck

kit-tck is the specification's **technology compatibility kit**: a program that reads a published kit and checks it against the spec, the way a compiler test suite checks a compiler. It checks the image, not your source, so it catches what the frontend, a hand edit or another tool actually published.

### Get it

It's released with the spec, one archive per platform with a checksum file. The lab's download for arm64:

```console runnable
$ cd /home/learner/kits && curl -fsSL --max-time 60 -O https://github.com/docker/sandbox-kit-spec/releases/download/v3.0.0-m.6/kit-tck_3.0.0-m.6_linux_arm64.tar.gz -O https://github.com/docker/sandbox-kit-spec/releases/download/v3.0.0-m.6/checksums.txt && grep linux_arm64.tar.gz checksums.txt | sha256sum -c - && tar -xzf kit-tck_3.0.0-m.6_linux_arm64.tar.gz -C bin && ls bin
kit-tck_3.0.0-m.6_linux_arm64.tar.gz: OK
LICENSE
README.md
kit-tck
```

- **`curl -fsSL -O … -O …`** downloads two files, each saved under its remote name (`-O`). `-f` fails on an HTTP error instead of saving the error page, `-s` hides the progress bar, `-S` still shows errors, and `-L` follows GitHub's redirect to the file's storage.
- **`grep … | sha256sum -c -`** feeds the archive's line from `checksums.txt` to `sha256sum`, which checks the file and prints `OK`. The `&&` chain stops at a mismatch.
- **`tar -xzf … -C bin`** extracts into `bin`: the binary, its license and a README.

The sandbox image has it already, at `/usr/local/bin/kit-tck`, installed the same way from the same release.

```console runnable
$ kit-tck version
3.0.0-m.6 (fbd51695)
$ kit-tck --help
kit-tck 3.0.0-m.6 (fbd51695)

usage:
  kit-tck validate <reference>     check a kit in a registry
  kit-tck validate --plain-http <ref>
                                   ... over HTTP (implied for localhost)
  kit-tck validate --layout <dir> <tag>
                                   check a kit in an OCI layout directory
  kit-tck inspect <reference>      print a kit's descriptor and content recipe
                                   (--layout and --plain-http as for validate)
  kit-tck inspect --dockerfile <ref>  ... only the recipe, as staged
  kit-tck inspect --descriptor <ref>  ... only the descriptor
  kit-tck inspect --platform <os/arch> <ref>
                                   ... from one image of a multi-platform kit
                                   (--descriptor/--dockerfile read the host's
                                   when the images differ)
  kit-tck runtime --adapter <path> [--fixtures <dir>]
                                    check a runtime through its adapter
  kit-tck version                  print the build version and revision

reporting:
  --verbose, -v                    list the checks that passed (validate, runtime)
  --format text|json               json reports every check and its spec link,
                                   or for inspect, the sources as data
  --color auto|always|never        auto follows the terminal and NO_COLOR
```

- **`fbd51695`** is the same commit as the frontend's: kit-tck and the frontend are built from one repository and released together.
- **`validate`** checks a kit. **`--plain-http`** talks to a registry without TLS, and it's "implied for localhost" (from the help), so the lab never types it.
- **`--layout <dir> <tag>`** checks a kit in an OCI layout directory on disk, without a registry.
- **`inspect`** prints what the kit carries. `--platform` picks one image of a multi-platform kit; without it, `--descriptor` and `--dockerfile` read the image for the machine you're on.
- **`runtime --adapter`** checks a runtime, not a kit: something that runs kits, like `sbx`, driven through an adapter program. Kit authors don't need it.
- **`--color auto`** colors output on a terminal and not in a pipe, and turns color off when `NO_COLOR` is set.

`validate --help` and `inspect --help` print the same usage, then `kit-tck: flag: help requested`, and exit 1, so don't run them in a script that stops on errors:

```console runnable
$ kit-tck validate --help >/dev/null 2>&1; echo "exit $?"; kit-tck inspect --help 2>&1 | tail -n 1
exit 1
kit-tck: flag: help requested
```

### Read a report

labtool 1.2.0, single-platform:

```console runnable
$ kit-tck validate localhost:5000/lab/labtool:1.2.0
kit-tck 3.0.0-m.6 (fbd51695) · validate · localhost:5000/lab/labtool:1.2.0

linux/arm64
  warned
    ! index-annotations    index carries no vnd.docker.sandbox.kit.descriptor annotation; consumers
                           fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.schema-version annotation;
                           consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.capabilities annotation;
                           consumers fall back to the platform manifest [SPEC-v3 §9.3]
    ! index-annotations    index carries no vnd.docker.sandbox.kit.built-by annotation; consumers
                           fall back to the platform manifest [SPEC-v3 §9.3]
  18 checks · 1 warned · 17 passed

✓ conforms

specification
  SPEC-v3 §9.3   https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#93-annotations
```

- **The first line** names the tool, its version, the suite (`validate`) and the target.
- **`linux/arm64`** heads the results for that image. Platforms with identical results share a heading, as 1.3.0's did.
- **Groups**: `failed` (`✗`), `warned` (`!`), `skipped` (`–`), and, with `--verbose`, `passed` (`✓`). Each line gives the check's name, what it found, and the requirement in brackets.
- **`18 checks · 1 warned · 17 passed`** counts checks, not lines. One check produced the four warnings.
- **`✓ conforms`** is the verdict. Warnings don't affect it; a single failure turns it into `✗ does not conform`.
- **`specification`** links each requirement cited above to its section of the spec, pinned to kit-tck's own version.

The exit status follows the verdict: 0 for `✓ conforms`, warnings or not; 1 for `✗ does not conform`; and 1 when kit-tck can't check at all:

```console runnable
$ kit-tck validate localhost:5000/lab/nothere:1.0.0; echo "exit $?"
kit-tck: resolve 1.0.0: localhost:5000/lab/nothere:1.0.0: not found
exit 1
```

So `kit-tck validate <ref> && <publish step>` stops on a failure or a missing image and goes on through warnings.

An image that isn't a kit fails at the first check, which is the only one that runs:

```console runnable
$ kit-tck validate debian:trixie-slim
kit-tck 3.0.0-m.6 (fbd51695) · validate · debian:trixie-slim

linux/amd64, linux/arm/v5, linux/arm/v7, linux/arm64/v8, linux/386, linux/ppc64le, linux/riscv64, linux/s390x
  failed
    ✗ descriptor-annotation manifest carries no vnd.docker.sandbox.kit.descriptor annotation; this
                            is not a kit [SPEC-v3 §9.3]
  1 check · 1 failed

✗ does not conform

specification
  SPEC-v3 §9.3   https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#93-annotations
```

It read all eight of Debian's platforms, found no descriptor annotation on any, and stopped. `descriptor-annotation` isn't one of the eighteen checks: it's the gate before them.

### The eighteen checks

`--verbose` adds the `passed` group, so you see every check by name:

```console runnable
$ kit-tck validate localhost:5000/lab/labtool:1.2.0 --verbose
…
  passed
    ✓ descriptor-valid          [SPEC-v3 §9.3]
    ✓ schema-version-annotation [SPEC-v3 §9.3]
    ✓ capabilities-annotation   [SPEC-v3 §9.3]
    ✓ built-by-annotation       [SPEC-v3 §9.3]
    ✓ oci-annotations           [SPEC-v3 §9.3]
    ✓ at-least-one-layer        [SPEC-v3 §10]
    ✓ staged-sources            [SPEC-v3 §10]
    ✓ staged-recipe             [SPEC-v3 §10]
    ✓ agent-context-staged      [agent-context@1]
    ✓ image-config              [SPEC-v3 §10]
    ✓ overlay-home-ownership    [SPEC-v3 §10]
    ✓ overlay-links-resolve     [SPEC-v3 §10]
    ✓ sbx-platform-floor        [sbx@1]
    ✓ sbx-persistent-env        [sbx@1]
    ✓ derived-provides          [SPEC-v3 §9.6]
    ✓ merged-set                [SPEC-v3 §9.5]
    ✓ merged-set-declarations   [SPEC-v3 §9.5]
  18 checks · 1 warned · 17 passed
…
```

With `index-annotations`, that's eighteen. What each one checks, from kit-tck's source, and whether it fails or warns:

| Check | What it checks | On a problem |
| --- | --- | --- |
| `descriptor-valid` | The descriptor annotation decodes and passes the spec's rules for a published descriptor | fail |
| `schema-version-annotation` | `vnd.docker.sandbox.kit.schema-version` equals the descriptor's `schemaVersion` | fail |
| `capabilities-annotation` | `vnd.docker.sandbox.kit.capabilities` equals the sorted list of requested types, and is absent when there are none | fail |
| `built-by-annotation` | `built-by`, if present, decodes and names a frontend and a version. Absent is fine: older kits don't have it | fail |
| `oci-annotations` | Every `org.opencontainers.image.*` key the frontend manages matches what the descriptor derives, and `created`, `revision`, `base.name` and `base.digest` aren't there | fail |
| `at-least-one-layer` | The manifest lists a layer | fail |
| `staged-sources` | `/usr/share/sandbox/kit/<stem>/kit.yaml` exists and decodes to the same document as the annotation | fail |
| `staged-recipe` | `kit.dockerfile` is staged when the kit has a recipe | fail |
| `agent-context-staged` | A `contentFile` is directly in the kit's own staged directory, isn't `kit.yaml` or `kit.dockerfile`, and exists | fail |
| `image-config` | The config parses; a workload has an entrypoint or a command | fail |
| `overlay-home-ownership` | A mixin ships `/home` owned by root and `/home/agent` owned by 1000, if it ships them | fail |
| `overlay-links-resolve` | A mixin's symlinks resolve within its own layers | warn (the spec says SHOULD) |
| `sbx-platform-floor` | Only with `sbx@1`: the kit is a workload, its user is declared and exists, and `/bin/sh` and `/bin/bash` are there and executable by that user | fail |
| `sbx-persistent-env` | Only with `sbx@1`: `BASH_ENV` is set, absolute, and names a file the image ships | warn |
| `derived-provides` | A workload's `deb/` or `apk/` entries match the packages installed in the image; a mixin carries none. Skipped for a merged set | fail (a warning if the package database is too large to read) |
| `merged-set` | A merged set has no recipe of its own and stages the sources of every kit it lists, plus its own | fail |
| `merged-set-declarations` | Fetches each listed kit at its recorded digest and checks the set's staged sources, re-exported arguments and merged declarations against them. Skipped if the kits can't be reached | fail |
| `index-annotations` | The index's kit annotations against the manifest's, as in the table above | warn or fail |

Checks that don't apply pass: labtool is a mixin without `sbx@1`, so `sbx-platform-floor` has nothing to check and passes. Two things it does **not** check, as this lesson showed: two kits in a set writing the same path, and files owned by some other user (the foreign-oci layer with `501/20`).

### JSON output

`--format json` reports every check with its spec link. The findings are per result, not at the top:

```console runnable
$ kit-tck validate localhost:5000/lab/labtool:1.2.0 --format json | jq "del(.findings)"
{
  "tool": "kit-tck",
  "version": "3.0.0-m.6",
  "revision": "fbd51695117b1de52db2b2674019dd6b629ba0ba",
  "suite": "validate",
  "target": "localhost:5000/lab/labtool:1.2.0",
  "conforms": true,
  "results": [
    {
      "platforms": [
        "linux/arm64"
      ],
      "conforms": true,
      "summary": {
        "checks": 18,
        "failed": 0,
        "warned": 1,
        "skipped": 0,
        "passed": 17
      },
      "findings": [
        {
          "severity": "warn",
          "check": "index-annotations",
          "requirement": "SPEC-v3 §9.3",
          "detail": "index carries no vnd.docker.sandbox.kit.descriptor annotation; consumers fall back to the platform manifest",
          "spec": "https://github.com/docker/sandbox-kit-spec/blob/v3.0.0-m.6/docs/spec/SPEC-v3.md#93-annotations"
        },
        …
      ],
      "passed": [
        "descriptor-valid",
        "schema-version-annotation",
        …
        "merged-set-declarations"
      ]
    }
  ]
}
$ kit-tck validate localhost:5000/lab/labtool:1.2.0 --format json | jq ".findings[0:2]"
null
```

`del(.findings)` was meant to drop a top-level list, and there isn't one: `.findings` at the top is `null`. The structure:

- **Top level**: `tool`, `version`, `revision` (the full commit), `suite`, `target`, and `conforms` for the whole kit.
- **`results[]`**: one entry per group of platforms, with its own `conforms`, a `summary` of counts, `findings[]` (each with `severity`, `check`, `requirement`, `detail` and a `spec` URL) and `passed[]`, the names of the checks that passed.

So a script reads `.results[].findings[]`:

```console runnable
$ kit-tck validate --format json localhost:5000/lab/labtool:1.2.0 | jq -c ".results[0].findings | map(.check) | unique"
["index-annotations"]
```

A kit that fails shows both severities. This is a mixin whose `/home/agent` isn't owned by 1000, the mistake from the home-ownership section:

```console runnable
$ kit-tck validate --format json localhost:5000/lab/dotfiles:1.0.0 | jq -c "[.results[].findings[] | {severity, check}] | unique"
[{"severity":"warn","check":"index-annotations"},{"severity":"fail","check":"overlay-home-ownership"}]
```

`unique` also sorts, and the severities you'll see are `warn` and `fail`. The pipeline exited 1: the lab's shell runs with `pipefail`, so kit-tck's status came through `jq`. For a count instead of a list:

```console runnable
$ kit-tck validate --format json localhost:5000/lab/labtool:1.2.0 | jq -c ".results[].summary"
{"checks":18,"failed":0,"warned":1,"skipped":0,"passed":17}
```

### inspect

`inspect` shows what a kit carries: the descriptor from the image's staged sources, and the recipe.

```console runnable
$ kit-tck inspect --descriptor localhost:5000/lab/labtool:1.2.0 | head -n 8
schemaVersion: "3"
displayName: Lab tool
description: A one-script tool mixin for the course
licenses:
  - MIT
kind: mixin
provides:
  - labtool@1.2.0
$ kit-tck inspect localhost:5000/lab/labtool:1.2.0 --dockerfile
FROM scratch
ARG LABTOOL_VERSION
COPY --chmod=755 <<SCRIPT /usr/local/bin/labtool
#!/bin/sh
mode=\$(cat /home/agent/.config/labtool/mode 2>/dev/null || echo unset)
echo "labtool ${LABTOOL_VERSION} mode=\$mode"
SCRIPT
```

`--descriptor` prints the document decoded and written out as YAML again, two-space indented, in the published JSON's order (`displayName` before `kind`), not in the staged file's. It's the same document either way. Without either flag, `inspect` prints both under headings with their paths, as it did for greet at the start of the lesson.

For one platform of a multi-platform kit:

```console runnable
$ kit-tck inspect --descriptor --platform linux/amd64 localhost:5000/lab/labtool:1.3.0 | head -n 12
schemaVersion: "3"
displayName: Lab tool
description: A one-script tool mixin for the course
licenses:
  - MIT
kind: mixin
provides:
  - labtool@1.3.0
capabilities:
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:
[exit 141]
```

Exit 141 is 128 + 13, SIGPIPE: `head` closed the pipe after 12 lines while kit-tck was still writing. The lab's shell runs with `pipefail`, which reports it. Nothing went wrong.

`inspect --format json` gives the sources as data:

```console runnable
$ kit-tck inspect --format json localhost:5000/lab/labtool:1.2.0 | jq "{keys: keys, sources: (.results[0] | keys)}"
{
  "keys": [
    "results",
    "revision",
    "suite",
    "target",
    "tool",
    "version"
  ],
  "sources": [
    "descriptor",
    "descriptorPath",
    "dockerfile",
    "dockerfilePath",
    "platforms"
  ]
}
$ kit-tck inspect --format json localhost:5000/lab/labtool:1.2.0 | jq -c "paths(scalars) | map(tostring) | join(\".\")" | cut -c1-120 | head -n 12
"tool"
"version"
"revision"
"suite"
"target"
"results.0.platforms.0"
"results.0.descriptorPath"
"results.0.descriptor.schemaVersion"
"results.0.descriptor.displayName"
"results.0.descriptor.description"
"results.0.descriptor.licenses.0"
"results.0.descriptor.kind"
```

`descriptor` is an object, not a string, so jq reads a field directly:

```console runnable
$ kit-tck inspect --format json localhost:5000/lab/labtool:1.2.0 | jq -c ".results[0].descriptor.provides"
["labtool@1.2.0"]
```

`paths(scalars)` lists the path to every leaf value, and `map(tostring) | join(".")` writes each as a dotted string, a quick map of any JSON document.

### A layout on disk

`--layout` checks an OCI layout directory, the format `--output type=oci` writes. No registry and no push:

```console runnable
$ docker buildx build -f labtool/labtool.yaml --output type=oci,dest=/home/learner/kits/oci,tar=false labtool/
…
#11 [kit] stage sources /usr/share/sandbox/kit/labtool
$ ls /home/learner/kits/oci; jq . /home/learner/kits/oci/index.json
blobs
index.json
ingest
oci-layout
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:56d560b2046bc4b7d47889a5e1869f8e4d2a29161c7136bd9ec9af7d35cb65cc",
      "size": 2672,
      "annotations": {
        "org.opencontainers.image.created": "2026-09-29T04:11:29Z",
        "org.opencontainers.image.ref.name": "latest"
      },
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
    }
  ]
}
$ kit-tck validate --layout /home/learner/kits/oci latest
kit-tck 3.0.0-m.6 (fbd51695) · validate · /home/learner/kits/oci latest

  18 checks · 18 passed

✓ conforms
$ kit-tck validate --layout /home/learner/kits/oci $(jq -r ".manifests[0].digest" /home/learner/kits/oci/index.json) | tail -n 6
kit-tck 3.0.0-m.6 (fbd51695) · validate · /home/learner/kits/oci sha256:56d560b2046bc4b7d47889a5e1869f8e4d2a29161c7136bd9ec9af7d35cb65cc

  18 checks · 18 passed

✓ conforms
```

- **`tar=false`** writes a directory instead of a tarball: `blobs/sha256/` holds every blob, `index.json` is the entry point, `oci-layout` marks the format version, and `ingest` is the content store's staging area for blobs being written.
- **`index.json`** lists one image manifest, 2672 bytes like the pushed one (this build ran an hour earlier, so its digest differs). This export has no attestation manifest, so there's no image index to warn about and all 18 checks pass.
- **`org.opencontainers.image.ref.name: latest`** is the tag inside the layout. With no `name=` in `--output`, it's `latest`. That's the `<tag>` `--layout` takes, and a manifest digest works too.
- **`org.opencontainers.image.created`** is here, though the frontend never emits it. The OCI exporter put it on this entry in `index.json`; it isn't in the kit's manifest, and `oci-annotations` looks only there. `SOURCE_DATE_EPOCH` sets it too: the BuildKit docs list "the `org.opencontainers.image.created` annotation in the OCI Image Index" among the values it controls.

```quiz
id: tck-exit
question: "A release job runs `kit-tck validate $REF && push-to-catalog $REF`. kit-tck reports `18 checks · 1 warned · 17 passed` for a single-platform kit. What happens?"
options:
  - text: "The push runs: warnings keep `✓ conforms` and exit status 0"
    correct: true
  - text: "The push is skipped: any warning exits non-zero"
    why: "Only failures, errors and `--help` exit 1. The lab's warned kits all exited 0."
  - text: "The push is skipped because index-annotations is a failure on single-platform kits"
    why: "A missing index annotation is a warning; readers fall back to the manifest. Only a disagreement, or an annotation on the index alone, fails."
  - text: "kit-tck can't check a single-platform kit"
    why: "It checks it fine; it printed a platform heading and 18 checks."
explain: "To gate on warnings too, read `--format json` and test `.results[].summary.warned`."
```

## Practice

```checklist
id: kits-checklist
title: Before you publish a kit
intro: Run through this list for every kit you push.
items:
  - id: syntax
    text: "The descriptor starts with `# syntax=docker/sandbox-kit:3` and `schemaVersion: \"3\"`, quoted."
  - id: provides
    text: "Every `provides` entry has a version, its own `@version` or the `version:` field."
  - id: args
    text: "Each argument is in one phase: `buildArg` for the build, `env` or a reference for create. A `pattern` or `enum` guards any value a user types."
  - id: context
    text: "Long agent guidance is in a file named by `contentFile`, not inline, so it goes into a layer instead of the manifest."
  - id: overlay
    text: "A mixin's recipe ends `FROM scratch` and copies only what it adds, owned by root, with `/home/agent` (if it ships one) owned by 1000."
  - id: platforms
    text: "Built with `--platform linux/amd64,linux/arm64`, and `SOURCE_DATE_EPOCH` plus `rewrite-timestamp=true` if the digest should survive a rebuild."
  - id: tck
    text: "`kit-tck validate` says `✓ conforms`, and you've read every warning."
  - id: sets
    text: "A set pins its kits with `digest` if rebuilds must use the same images, and restates the `enum` or `pattern` of every argument it re-exports."
  - id: sign
    text: "Signed with `sbx kit sign` if consumers require signatures. Only a published image can be."
```

```mistakes Common mistakes
- **An unquoted `schemaVersion: 3`.** YAML reads a number, and the field is a string. Write `"3"`.
- **Setting the Dockerfile's build argument instead of the kit's.** `--build-arg LABTOOL_VERSION=nine` is replaced by the frontend's own value. Use the kit's name: `--build-arg version=1.3.0`.
- **An unversioned `provides` with no `version:` field.** Publishing needs a version for every entry, so `requires` ranges can be checked.
- **A mixin built on a full base image.** Only the recipe's final stage is published, and a `FROM debian` final stage ships Debian's files as the mixin's. Build in a stage and end with `FROM scratch` and a `COPY --from`.
- **A home with the wrong owners.** A layer's entries for `home` and `home/agent` replace the base's, owners included. A plain `COPY` makes them root's, and `COPY --chown=1000:1000` makes `/home` itself the agent's. Build the tree in a stage with `/home` root's and `/home/agent` down 1000's, or stay out of the home, and let kit-tck check it.
- **Expecting a mixin to run under `docker run`.** It has no command and usually no shell. Run it on a workload, in a set or in a sandbox.
- **Long inline guidance.** It stays in the descriptor, so every preflight downloads it. Use `contentFile`.
- **Two kits in a set writing the same path.** The build orders layers by `requires`, not by the list, and neither the build nor kit-tck reports the collision.
- **Reading a kit with crane on the wrong platform.** A kit with an attestation is an index. Pass `--platform`, or crane picks `linux/amd64` and fails on an arm64-only kit.
- **Trusting that a rebuild keeps the digest.** It does only while the build cache holds the old layers. Set `SOURCE_DATE_EPOCH` and `rewrite-timestamp=true`.
- **Treating index warnings as failures.** `index-annotations` warnings leave the kit conforming, and `sbx` reads the platform manifest. A failure is a disagreement, or an annotation only on the index.
```

```task
id: publish-mixin
title: Publish a mixin for two platforms
goal: |
  This is the greet kit from the start of the lesson, grown up. A registry runs at `localhost:5000`. In `~/lab/greet/`, write the kit in the companion-pair form:

  1. `greet.yaml`, a mixin with `displayName: Greet`, `provides: ["greet@1.0.0"]`, and one argument `name` with `default: world`, `pattern: '^[a-z]+$'`, passed to the recipe as the build argument `GREET_NAME`. It requests `agent-context@1` with its guidance in `greet-context.md`.
  2. `greet.dockerfile`, a recipe that starts `FROM scratch` and installs an executable `/usr/local/bin/greet` that prints `hello <name>`.
  3. `greet-context.md`, containing the line: Run `greet` to say hello.

  Build it with the name `kits` for `linux/amd64` and `linux/arm64`, and push it as `localhost:5000/lab/greet:1.0.0`.
hints:
  - "The companion-pair form is the labtool kit's: the Dockerfile shares the descriptor's stem, and the frontend finds it on its own. `contentFile: ./greet-context.md` is relative to the descriptor."
  - "A `COPY --chmod=755 <<EOT /usr/local/bin/greet` heredoc writes the script. Leave the delimiter unquoted so `${GREET_NAME}` is replaced at build time."
  - "Set the kit's argument, not the Dockerfile's: `--build-arg name=kits`. Two platforms: `--platform linux/amd64,linux/arm64`, with `-t … --push`."
setup: |
  docker rm -f -v registry >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  rm -rf /home/learner/lab/greet
  mkdir -p /home/learner/lab/greet
  until curl -sf localhost:5000/v2/ >/dev/null; do sleep 1; done
checks:
  - name: The tag is an index with an image for each platform
    run: crane manifest --insecure localhost:5000/lab/greet:1.0.0 2>/dev/null | jq -c '[.manifests[].platform | select(.os == "linux") | .architecture] | sort'
    expect: '["amd64","arm64"]'
  - name: The descriptor declares the mixin, its version and its argument
    run: crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/greet:1.0.0 2>/dev/null | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c '[.kind, .displayName, .provides, .args.name]'
    expect: '["mixin","Greet",["greet@1.0.0"],{"default":"world","pattern":"^[a-z]+$","buildArg":"GREET_NAME"}]'
  - name: The amd64 image greets kits
    run: crane export --insecure --platform linux/amd64 localhost:5000/lab/greet:1.0.0 - 2>/dev/null | tar -xOf - usr/local/bin/greet | sh
    expect: "hello kits"
  - name: The script is executable
    run: crane export --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/greet:1.0.0 - 2>/dev/null | tar -tvf - | grep ' usr/local/bin/greet$' | cut -c1-10
    expect: "-rwxr-xr-x"
  - name: The guidance is staged and the descriptor points at it
    run: |
      crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/greet:1.0.0 2>/dev/null | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c '.capabilities[] | select(.type | endswith("/agent-context@1")) | .config'
      crane export --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/greet:1.0.0 - 2>/dev/null | tar -xOf - usr/share/sandbox/kit/greet/greet-context.md
    expect: |
      {"contentFile":"/usr/share/sandbox/kit/greet/greet-context.md"}
      Run `greet` to say hello.
  - name: The recipe was staged from the companion Dockerfile
    run: crane export --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/greet:1.0.0 - 2>/dev/null | tar -xOf - usr/share/sandbox/kit/greet/kit.dockerfile | head -n 1
    expect: "FROM scratch"
  - name: kit-tck passes both platforms with no warning
    run: kit-tck validate --format json localhost:5000/lab/greet:1.0.0 2>/dev/null | jq -c '[.conforms, ([.results[].summary.warned] | add), ([.results[].platforms[]] | sort)]'
    expect: '[true,0,["linux/amd64","linux/arm64"]]'
  - name: The pattern refuses a capital letter
    run: docker buildx build -q -f /home/learner/lab/greet/greet.yaml --build-arg name=Kits /home/learner/lab/greet 2>&1 | grep -o 'does not match pattern.*'
    expect: 'does not match pattern "^[a-z]+$"'
solution: |
  cat > /home/learner/lab/greet/greet.yaml <<'Y'
  # syntax=docker/sandbox-kit:3
  schemaVersion: "3"
  kind: mixin
  displayName: Greet
  args:
    name:
      default: world
      pattern: '^[a-z]+$'
      buildArg: GREET_NAME
  provides: ["greet@1.0.0"]
  capabilities:
    - type: com.docker.sandbox/agent-context@1
      config:
        contentFile: ./greet-context.md
  Y
  cat > /home/learner/lab/greet/greet.dockerfile <<'Y'
  FROM scratch
  ARG GREET_NAME
  COPY --chmod=755 <<EOT /usr/local/bin/greet
  #!/bin/sh
  echo "hello ${GREET_NAME}"
  EOT
  Y
  echo 'Run `greet` to say hello.' > /home/learner/lab/greet/greet-context.md
  docker buildx build -f /home/learner/lab/greet/greet.yaml --build-arg name=kits \
    --platform linux/amd64,linux/arm64 -t localhost:5000/lab/greet:1.0.0 --push /home/learner/lab/greet
```

```task
id: compose-a-set
title: Compose a team set
goal: |
  A registry at `localhost:5000` holds two kits, and their sources are in `~/lab/kits/`: `mini:1.0.0`, a small Debian workload, and `lint:1.0.0`, a mixin with a `mode` argument (`check` or `fix`).

  Write `~/lab/team/team.yaml`, a set with `displayName: Team` and `version: "1.0.0"` that:

  1. lists both kits by their references;
  2. declares its own argument `lint_mode`, default `check`, allowed values `check` and `fix`, and passes it to lint's `mode`;
  3. adds a runtime network allow for `packages.example.com:443`;
  4. adds agent guidance with the text: Run lint before you report a task done.

  Push it as `localhost:5000/lab/team:1.0.0`.
hints:
  - "A set has `kind: set` and a `kits:` list of `- ref: <reference>` entries. Arguments for one kit go under that entry's `args:`."
  - "Re-export with `mode: ${{ kit.args.lint_mode }}`. lint's own declaration is gone after the merge, so `lint_mode` has to restate the `enum`, or the build refuses it."
  - "The set's own `network-policy@1` and inline `agent-context@1` capabilities merge with the kits'. Build with `docker buildx build -f team.yaml … --push ~/lab/team`."
setup: |
  docker rm -f -v registry >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  rm -rf /home/learner/lab/kits /home/learner/lab/team
  mkdir -p /home/learner/lab/kits/mini /home/learner/lab/kits/lint /home/learner/lab/team
  cat > /home/learner/lab/kits/mini/mini.yaml <<'Y'
  # syntax=docker/sandbox-kit:3
  schemaVersion: "3"
  kind: workload
  displayName: Mini
  version: "1.0.0"
  provides: ["mini"]
  capabilities:
    - type: com.docker.sandbox/sbx@1
    - type: com.docker.sandbox/agent-context@1
      config:
        filename: AGENTS.md
        content: A small Debian shell with no extra tools.
  build: |
    FROM debian:trixie-slim
    RUN groupadd --gid 1000 agent \
        && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash agent
    USER agent
    WORKDIR /home/agent
    ENTRYPOINT ["bash"]
  Y
  cat > /home/learner/lab/kits/lint/lint.yaml <<'Y'
  # syntax=docker/sandbox-kit:3
  schemaVersion: "3"
  kind: mixin
  displayName: Lint
  args:
    mode:
      default: check
      enum: [check, fix]
  provides: ["lint@1.0.0"]
  capabilities:
    - type: com.docker.sandbox/network-policy@1
      config:
        runtime:
          allow: ["rules.example.com:443"]
    - type: com.docker.sandbox/lifecycle@1
      config:
        files:
          - path: /home/agent/.config/lint/mode
            content: "${{ kit.args.mode }}"
  build: |
    FROM scratch
    COPY --chmod=755 <<'EOT' /usr/local/bin/lint
    #!/bin/sh
    echo "lint mode=$(cat /home/agent/.config/lint/mode 2>/dev/null || echo unset)"
    EOT
  Y
  until curl -sf localhost:5000/v2/ >/dev/null; do sleep 1; done
  for k in mini lint; do docker buildx build -q -f /home/learner/lab/kits/$k/$k.yaml -t localhost:5000/lab/$k:1.0.0 --push /home/learner/lab/kits/$k >/dev/null; done
checks:
  - name: The set is a workload that records both kits by digest
    run: crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/team:1.0.0 2>/dev/null | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c '[.kind, (.kits | map(.ref) | sort), (.kits | map(.digest | test("^sha256:[0-9a-f]{64}$")))]'
    expect: '["workload",["localhost:5000/lab/lint:1.0.0","localhost:5000/lab/mini:1.0.0"],[true,true]]'
  - name: lint_mode is declared with its enum and reaches lint's mode file
    run: crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/team:1.0.0 2>/dev/null | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c '[.args, (.kits[] | select(.ref | endswith("/lint:1.0.0")) | .args), (.capabilities[] | select(.type | endswith("/lifecycle@1")) | .config.files[0].content)]'
    expect: '[{"lint_mode":{"default":"check","enum":["check","fix"]}},{"mode":"${{ kit.args.lint_mode }}"},"${{ kit.args.lint_mode }}"]'
  - name: The network rules of the set and lint are merged
    run: crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/team:1.0.0 2>/dev/null | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c '.capabilities[] | select(.type | endswith("/network-policy@1")) | .config.runtime.allow | sort'
    expect: '["packages.example.com:443","rules.example.com:443"]'
  - name: The guidance of mini and the set is merged into one file
    run: |
      crane manifest --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/team:1.0.0 2>/dev/null | jq -r '.annotations["vnd.docker.sandbox.kit.descriptor"]' | jq -c '.capabilities[] | select(.type | endswith("/agent-context@1")) | .config'
      crane export --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/team:1.0.0 - 2>/dev/null | tar -xOf - usr/share/sandbox/kit/team/context.md | tail -n 1
    expect: |
      {"contentFile":"/usr/share/sandbox/kit/team/context.md","filename":"AGENTS.md"}
      Run lint before you report a task done.
  - name: The set stages its own sources and both kits'
    run: crane export --insecure --platform linux/$(docker version -f '{{.Server.Arch}}') localhost:5000/lab/team:1.0.0 - 2>/dev/null | tar -tf - | grep -o '^usr/share/sandbox/kit/[a-z]*/kit.yaml$' | sort
    expect: |
      usr/share/sandbox/kit/lint/kit.yaml
      usr/share/sandbox/kit/mini/kit.yaml
      usr/share/sandbox/kit/team/kit.yaml
  - name: The image runs lint as the agent user
    run: docker run --rm localhost:5000/lab/team:1.0.0 -c 'lint; id -un' 2>&1
    expect: |
      lint mode=unset
      agent
  - name: kit-tck finds no failure
    run: kit-tck validate --format json localhost:5000/lab/team:1.0.0 2>/dev/null | jq -c '[.conforms, [.results[].findings[] | select(.severity == "fail") | .check]]'
    expect: '[true,[]]'
solution: |
  cat > /home/learner/lab/team/team.yaml <<'Y'
  # syntax=docker/sandbox-kit:3
  schemaVersion: "3"
  kind: set
  displayName: Team
  version: "1.0.0"
  args:
    lint_mode:
      default: check
      enum: [check, fix]
  kits:
    - ref: localhost:5000/lab/mini:1.0.0
    - ref: localhost:5000/lab/lint:1.0.0
      args:
        mode: ${{ kit.args.lint_mode }}
  capabilities:
    - type: com.docker.sandbox/network-policy@1
      config:
        runtime:
          allow: ["packages.example.com:443"]
    - type: com.docker.sandbox/agent-context@1
      config:
        content: Run lint before you report a task done.
  Y
  docker buildx build -f /home/learner/lab/team/team.yaml -t localhost:5000/lab/team:1.0.0 --push /home/learner/lab/team
```
