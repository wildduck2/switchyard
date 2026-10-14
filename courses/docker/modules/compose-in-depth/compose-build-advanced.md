---
id: compose-build-advanced
title: "Secrets, SSH, caches and platforms in Compose builds"
summary: "The build keys that need more than a folder and a Dockerfile, run one by one with real output: build secrets from files and environment variables, SSH agents and keys, cache sources and exports, extra named contexts, images built by other services (the \"Build dependent images\" page), multi-platform builds, privileged builds and entitlements, provenance and SBOM attestations, and every flag of `docker compose build`. It also shows where Compose v5.5.1 and the docs disagree: secret owners and modes, external secrets, the missing push warning, the classic builder's refusals, and the attestation links."
minutes: 60
objectives:
  - Give a build secrets from files and environment variables, and predict the file's owner and mode, what happens when a value is missing, and which secrets Compose silently leaves out
  - Forward an SSH agent or a key file to a build, from `compose.yaml` or `--ssh`, and read the errors when the agent or the key is missing
  - Import and export build caches with `cache_from` and `cache_to`
  - Use `additional_contexts` for folders, git repositories, images and other services' images, and build one service's image on top of another's in one build
  - Build for several platforms, and know the errors for platforms that do not match
  - Allow privileged steps with `privileged`, `entitlements` and `--builder`, and set `provenance` and `sbom`
  - Use every flag of `docker compose build`, including `--print`, `--check`, `--push`, `--with-dependencies` and the hidden ones
sources:
  - title: Compose Build Specification
    url: https://docs.docker.com/reference/compose-file/build/
  - title: docker compose build
    url: https://docs.docker.com/reference/cli/docker/compose/build/
  - title: Build dependent images
    url: https://docs.docker.com/compose/how-tos/dependent-images/
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/pkg/compose
    kind: tool
    note: "pkg/compose/build_bake.go: toBakeSecrets, toBakeSSH, additionalContexts, bakeEntitlements, bakeOutputs and bakeArgs; cmd/compose/build.go for the flags. Quoted here from v5.5.1."
  - title: Buildx bake --allow
    url: https://docs.docker.com/reference/cli/docker/buildx/bake/#allow
    kind: docs
    note: "The entitlements Bake asks for: fs.read, security.insecure, network.host."
---

The build section lesson covered the keys every build uses. This one covers the rest: the keys that hand a build something from outside its context (secrets, SSH keys, caches, other contexts, other services' images), the ones that change what comes out (platforms, attestations), the ones that need extra permission (privileged steps), and the flags of `docker compose build`.

All the output below comes from Compose v5.5.1 and Buildx v0.37.1 against Docker Engine 29.8.1 with the containerd image store, the lab machine's setup. Every build goes through `docker buildx bake` on the default builder, as the previous lesson showed, and `docker compose build --print` shows the Bake target each key turns into.

## secrets

A build secret is a file or a value that one `RUN` step can read while it runs, and that never ends up in the image. The Dockerfile asks for it with `RUN --mount=type=secret` (the build secrets lesson); `build.secrets` in the Compose file says which of the project's secrets the build may have. The secrets themselves are declared in the top-level `secrets` section, like the services' secrets in the secrets and configs lesson.

This project gives its build three secrets, two from files and one from an environment variable:

```console runnable
$ cat Dockerfile compose.yaml
FROM busybox:1.37
RUN --mount=type=secret,id=token ls -ln /run/secrets/ && cat /run/secrets/token
RUN --mount=type=secret,id=cert,required=true,target=/root/cert ls -ln /root/cert && cat /root/cert
RUN --mount=type=secret,id=api_key,env=API_KEY echo "API_KEY has ${#API_KEY} characters"
RUN --mount=type=secret,id=cert,uid=103,gid=103,mode=0440,target=/root/cert2 ls -ln /root/cert2
services:
  app:
    build:
      context: .
      secrets:
        - token
        - source: server-certificate
          target: cert
          uid: "103"
          gid: "103"
          mode: 0440
        - api_key
secrets:
  token:
    file: ./token.txt
  server-certificate:
    file: ./server.cert
  api_key:
    environment: API_KEY
$ API_KEY=lab-key-123 docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.137 total 4
#6 0.137 -r--------    1 0        0                9 Sep 30 04:43 token
#6 0.137 labtoken
#7 0.152 -r--------    1 0        0               25 Sep 30 04:43 /root/cert
#7 0.153 -----BEGIN LAB CERT-----
#8 0.143 API_KEY has 11 characters
#9 0.132 -r--r-----    1 103      103             25 Sep 30 04:43 /root/cert2
```

`token.txt` holds `labtoken`, `server.cert` one line, and the shell sets `API_KEY` for this command only.

- `- token`, the short syntax: the secret `token`, with the ID `token` in the build. `RUN --mount=type=secret,id=token` mounts it at `/run/secrets/token`, the default path.
- `-r-------- 1 0 0`: owned by root (`0 0`), readable by its owner only (mode `0400`).
- `source: server-certificate` with `target: cert`: the long syntax. `target` is the ID the Dockerfile uses; the secret's name in the Compose file does not matter to the build.
- `/root/cert`: the Dockerfile's own `target=`, where the step wants the file.
- `uid: "103"`, `gid: "103"`, `mode: 0440`: ignored. Step `#7` still shows `-r-------- 0 0`. Only the Dockerfile can set the owner and mode: step `#9` mounts the same secret with `uid=103,gid=103,mode=0440` and gets `-r--r----- 103 103`.
- `environment: API_KEY`: the secret's value comes from an environment variable. `env=API_KEY` in the Dockerfile puts it into a variable of the step instead of a file; 11 characters is `lab-key-123`.

The docs describe the long syntax's `uid`, `gid` and `mode` as the owner and "permissions for the file to be mounted", with a default of "world-readable permissions (mode `0444`)". In a build none of that applies: the default is `0400` owned by root, and the three keys do nothing. They do apply to a service's secrets, where the secrets and configs lesson set them.

Compose passes each secret to Bake as a string. From the source (`pkg/compose/build_bake.go`):

```go
		switch {
		case def.Environment != "":
			env = append(env, fmt.Sprintf("%s=%s", def.Environment, project.Environment[def.Environment]))
			s = append(s, fmt.Sprintf("id=%s,type=env,env=%s", target, def.Environment))
		case def.File != "":
			s = append(s, fmt.Sprintf("id=%s,type=file,src=%s", target, def.File))
		}
```

```console runnable
$ API_KEY=lab-key-123 docker compose build --print 2>/dev/null | jq -c .target.app.secret
["id=token,type=file,src=/home/learner/lab/cb/sec/token.txt","id=cert,type=file,src=/home/learner/lab/cb/sec/server.cert","id=api_key,type=env,env=API_KEY"]
```

- `id=`: the `target`, or the secret's name when there is none.
- `type=file,src=`: the file, as an absolute path. The file is read by Buildx on your machine and streamed to the builder.
- `type=env,env=API_KEY`: the variable's name only. Compose runs Bake with `API_KEY` set to the value it looked up, so the value never appears in the Bake file.
- There is no field for `uid`, `gid` or `mode`, which is why they are ignored.
- There is no third case: a secret that is neither a file nor an environment variable, such as `external: true`, is skipped.

The secret is not in the image or its history:

```console runnable
$ API_KEY=lab-key-123 docker compose build -q && docker image history --no-trunc --format "{{.CreatedBy}}" sec-app | grep -c labtoken
 Image sec-app Building 
 Image sec-app Built 
0
$ docker run --rm sec-app ls /run/secrets /root
ls: /run/secrets: No such file or directory
/root:
```

`/run/secrets` and `/root/cert` existed only while their steps ran. `grep -c` counts the lines that contain `labtoken`: none.

### Where an environment secret's value comes from

For `environment:`, Compose looks the variable up in its own environment, the shell first and then `.env`, like any variable in the file. This project's Dockerfile prints the value, which a real one must never do:

```dockerfile
FROM busybox:1.37
RUN --mount=type=secret,id=api_key,env=API_KEY echo "API_KEY=[$API_KEY]"
```

```yaml
services:
  app:
    build:
      context: .
      secrets: [api_key]
secrets:
  api_key:
    environment: API_KEY
```

`.env` has one line, `API_KEY=from-dotenv`.

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.092 API_KEY=[from-dotenv]
$ API_KEY=from-shell docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.053 API_KEY=[from-shell]
```

With `.env` removed and nothing in the shell:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR|rror"
#6 0.070 API_KEY=[]
```

The step got an empty value, not an error. Compose passes an unset variable as an empty one (`project.Environment[def.Environment]` is `""`), so the secret exists, and it stays that way even when the Dockerfile says the secret is required:

```dockerfile
FROM busybox:1.37
RUN --mount=type=secret,id=api_key,env=API_KEY,required=true echo "API_KEY=[$API_KEY]"
```

```console runnable
$ docker compose build -q --no-cache 2>&1 | grep -E "failed|exit"; echo "exit ${PIPESTATUS[0]}"
exit 0
```

If a build must fail without the value, check it in the step: `test -n "$API_KEY"`.

### Secrets that are missing

A secret that the file does not declare stops Compose before it builds:

```yaml
services:
  app:
    build:
      context: .
      secrets:
        - token
        - nothere
secrets:
  token:
    file: ./token.txt
```

```console runnable
$ docker compose build -q; echo "exit $?"
service "app" refers to undefined build secret nothere: invalid compose project
exit 1
```

An `external` secret is declared, and Compose drops it without a word. With an optional mount, the step runs without it:

```dockerfile
FROM busybox:1.37
RUN --mount=type=secret,id=token cat /run/secrets/token || echo "no secret"
```

```yaml
services:
  app:
    build:
      context: .
      secrets:
        - token
secrets:
  token:
    external: true
```

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR|rror"; echo "exit ${PIPESTATUS[0]}"
#6 0.056 cat: can't open '/run/secrets/token': No such file or directory
#6 0.056 no secret
exit 0
```

The docs' own long-syntax example is this case, with `required=true`. Their Compose file, run as written:

```dockerfile
FROM busybox:1.37
RUN --mount=type=secret,id=cert,required=true,target=/root/cert ls -ln /root/cert
```

```yaml
services:
  frontend:
    build:
      context: .
      secrets:
        - source: server-certificate
          target: cert # secret ID in Dockerfile
          uid: "103"
          gid: "103"
          mode: 0440
secrets:
  server-certificate:
    external: true
```

```console runnable
$ docker compose build -q 2>&1 | grep -v "^ *$"; echo "exit ${PIPESTATUS[0]}"
 Image sec2-frontend Building 
Dockerfile:2
--------------------
   1 |     FROM busybox:1.37
   2 | >>> RUN --mount=type=secret,id=cert,required=true,target=/root/cert ls -ln /root/cert
   3 |     
--------------------
failed to solve: secret cert: not found
exit 1
$ docker compose build --print 2>/dev/null | jq -c .target.frontend.secret
null
```

- `secret cert: not found`: BuildKit's error when a required secret was not given to the build.
- `null`: the target has no secrets at all. External secrets are looked up by a platform such as Swarm, and a build has no such lookup.

The same error comes when the Dockerfile asks for a secret the service does not list, even if the top-level `secrets` has it: declaring a secret gives it to nobody.

```dockerfile
FROM busybox:1.37
RUN --mount=type=secret,id=token,required=true cat /run/secrets/token
```

```yaml
services:
  app:
    build:
      context: .
secrets:
  token:
    file: ./token.txt
```

```console runnable
$ docker compose build -q 2>&1 | grep -v "^ *$"; echo "exit ${PIPESTATUS[0]}"
 Image sec-app Building 
Dockerfile:2
--------------------
   1 |     FROM busybox:1.37
   2 | >>> RUN --mount=type=secret,id=token,required=true cat /run/secrets/token
   3 |     
--------------------
failed to solve: secret token: not found
exit 1
```

A file secret must also be inside the project folder, or Bake refuses to read it, like the Dockerfile in the previous lesson:

```console runnable
$ cat compose.yaml
services:
  app:
    build:
      context: ./app
      dockerfile: ../inside.Dockerfile
      secrets: [token]
secrets:
  token:
    file: /home/learner/lab/cb/files/token.txt
$ docker compose build -q; echo "exit $?"
 Image proj-app Building 
Your build is requesting privileges for following possibly insecure capabilities:
 - Read access to path ../files/token.txt
Pass "--allow=fs.read=../files/token.txt" to grant requested privileges.
Your full command with requested privileges:
/usr/libexec/docker/cli-plugins/docker-buildx bake --allow=fs.read=../files/token.txt --file - --progress rawjson --metadata-file /tmp/compose-build-metadataFile-1b815437-c101-42b7-8c57-6672ee36046c.json --allow fs.read=/home/learner/lab/cb/proj/app --progress=quiet
To disable filesystem entitlements checks, you can set BUILDX_BAKE_ENTITLEMENTS_FS=0 .
additional privileges requested
exit 1
```

The project folder was `~/lab/cb/proj`, and the token was in `~/lab/cb/files`.

```quiz
id: build-secret-mode
question: "A build secret uses the long syntax with `uid: \"1000\"` and `mode: 0444`, and the Dockerfile mounts it with `RUN --mount=type=secret,id=cert ls -ln /run/secrets/cert`. What does the step print?"
options:
  - text: "`-r--------` owned by `0 0`"
    correct: true
  - text: "`-r--r--r--` owned by `1000`"
    why: "That is what the docs describe, but Compose passes no owner or mode to the build."
  - text: "`-r--r--r--` owned by `0 0`, because `0444` is the default"
    why: "The docs say the default is `0444`; the capture shows `0400`."
  - text: "Nothing: `uid` and `mode` are errors in a build"
    why: "They are accepted and ignored."
explain: "A build secret is a root-owned `0400` file unless the Dockerfile's own `uid`, `gid` and `mode` options change it."
```

```quiz
id: build-secret-external
question: "`build.secrets` lists `token`, and the top-level secret `token` has `external: true`. The Dockerfile mounts it with `required=true`. What happens?"
options:
  - text: "The build fails with `secret token: not found`"
    correct: true
  - text: "Compose asks the Engine for the external secret"
    why: "A build has no such lookup, and Compose leaves external secrets out of the Bake target."
  - text: "Compose refuses the file before building"
    why: "It only refuses secrets that are not declared at all."
  - text: "The step runs with an empty file"
    why: "That happens for an unset environment secret, not an external one."
explain: "Only `file:` and `environment:` secrets reach a build. Anything else is dropped silently, and `required=true` turns that into BuildKit's `not found` error."
```

## ssh

`ssh` forwards SSH keys to the build, for steps that clone private repositories or copy files over SSH. The Dockerfile asks with `RUN --mount=type=ssh` (the build secrets lesson): the step gets a socket in `SSH_AUTH_SOCK`, and `ssh`, `git` and `ssh-add` use it as if an SSH agent ran in the step. The private key never enters the build; BuildKit forwards the agent's signing requests to your machine.

Each entry is `ID=path` or `default`:

- `default`: your SSH agent, the one in `SSH_AUTH_SOCK`.
- `myproject=./deploy_key`: a key file, or an agent socket, under the ID `myproject`, which the Dockerfile names with `id=myproject`.

This project uses both. `alpine/git` has `ssh-add`, which lists the keys the step can use:

```console runnable
$ cat Dockerfile compose.yaml
FROM alpine/git:v2.49.1
RUN --mount=type=ssh echo "default: $SSH_AUTH_SOCK" && ssh-add -l
RUN --mount=type=ssh,id=myproject echo "myproject: $SSH_AUTH_SOCK" && ssh-add -l
services:
  app:
    build:
      context: .
      ssh:
        - default
        - myproject=./deploy_key
$ ssh-add -l
256 SHA256:+8StKkuNbr5WgkS126XebzwoIe+9BZ5v/EGVngxYV0g lab-agent-key (ED25519)
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.079 default: /run/buildkit/ssh_agent.0
#6 0.081 256 SHA256:+8StKkuNbr5WgkS126XebzwoIe+9BZ5v/EGVngxYV0g lab-agent-key (ED25519)
#7 0.132 myproject: /run/buildkit/ssh_agent.0
#7 0.135 256 SHA256:nWlfF6o3EIeiHtI6q+MCcQnVeFA82KM7uWlvaJpudPY  (ED25519)
$ docker compose build --print 2>/dev/null | jq -c .target.app.ssh
["default=","myproject=/home/learner/lab/cb/ssh/deploy_key"]
```

- `ssh-add -l` on the lab machine: the agent holds one key, `lab-agent-key`, made for this demo with `ssh-keygen`.
- `/run/buildkit/ssh_agent.0`: the socket inside the step. It has the same path for every ID, but each step sees only the keys of its own ID.
- Step `#6`, the default ID: the agent's key, with its comment.
- Step `#7`, `myproject`: the key from `./deploy_key`, a second key made the same way. Its comment is empty: BuildKit loads the key file itself, and the comment is not part of the private key.
- `default=`: Compose's `ID=path` string, with an empty path. `./deploy_key` became an absolute path.

Compose v5.5.1 cannot print `ssh` as JSON:

```console runnable
$ docker compose config --format json | jq -c .services.app.build.ssh
json: error calling MarshalJSON for type types.SSHKey: invalid character ':' after top-level value
$ docker compose config | sed -n "/ssh:/,/^[^ ]/p"
      ssh:
        - default
        - 'myproject: /home/learner/lab/cb/ssh/deploy_key'
    networks:
      default: null
networks:
```

The YAML output works, and shows each key as `ID: path`.

The docs' own example path, `~/.ssh/myproject.pem`, works: `~` is the home folder. An agent socket can be given too, here from a variable:

```yaml
services:
  app:
    build:
      context: .
      ssh:
        - myproject=~/.ssh/myproject.pem
        - agent=${SSH_AUTH_SOCK}
```

The Dockerfile has one `RUN --mount=type=ssh,id=…,required=true ssh-add -l` step for each ID.

```console runnable
$ head -1 /home/learner/.ssh/myproject.pem
-----BEGIN RSA PRIVATE KEY-----
$ docker compose config | sed -n "/ssh:/,/networks:/p"
      ssh:
        - 'myproject: /home/learner/.ssh/myproject.pem'
        - 'agent: /home/learner/.ssh/agent/s.7YV0wBDIpd.agent.li3iqckm6d'
    networks:
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.090 2048 SHA256:sHQ0Ro67zYIaFUFZ4FEN/8y4G/dUefhBuNrnpbKPj/Y  (RSA)
#7 0.077 256 SHA256:mbJPdZN13oW1PrkwvDoHbwPZXnFFTGfWskMdgxDRicY lab-agent-key (ED25519)
```

- `BEGIN RSA PRIVATE KEY`: a PEM file, the docs' example format, made with `ssh-keygen -m PEM`.
- `${SSH_AUTH_SOCK}`: an ordinary Compose variable, replaced with the agent's socket path. The Dockerfile's `id=agent` step sees that agent's key.

### When the agent or the key is missing

`default` with no agent running fails before the build starts:

```console runnable
$ env -u SSH_AUTH_SOCK docker compose build -q 2>&1; echo "exit $?"
 Image ssh-app Building 
failed to convert agent config {default [] false}: invalid empty ssh agent socket: make sure SSH_AUTH_SOCK is set

exit 1
```

`env -u SSH_AUTH_SOCK` runs the command without that variable.

With no `ssh` in the Compose file, what happens depends on the mount. An optional mount runs the step with a socket that leads nowhere:

```yaml
services:
  app:
    build:
      context: .
```

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR|rror" | head -4
#6 0.053 default: /run/buildkit/ssh_agent.0
#6 0.054 Error connecting to agent: No such file or directory
#6 ERROR: process "/bin/sh -c echo \"default: $SSH_AUTH_SOCK\" && ssh-add -l" did not complete successfully: exit code: 2
0.054 Error connecting to agent: No such file or directory
```

The variable is set, the socket does not exist, and `ssh-add` fails. A mount with `required=true` fails earlier, with a clearer message:

```dockerfile
FROM alpine/git:v2.49.1
RUN --mount=type=ssh,required=true ssh-add -l
```

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -3
#6 ERROR: unset ssh forward key default
```

### The --ssh flag

`docker compose build --ssh` adds a key for one build, without editing the file:

```console runnable
$ docker compose --progress plain build --no-cache --ssh default 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.052 256 SHA256:O2HZAp5X3k6y7xJW7TlsBDdCm+MOAIHMVG0g4mjAGgo lab-agent-key (ED25519)
$ docker compose --progress plain build --no-cache --ssh= 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.062 256 SHA256:O2HZAp5X3k6y7xJW7TlsBDdCm+MOAIHMVG0g4mjAGgo lab-agent-key (ED25519)
```

(The agent key differs from the ones above because this capture made new keys.) `--ssh=`, with an empty value, means `default` too. Unlike `--build-arg`, the flag takes one value only; given twice, the last one wins:

```console runnable
$ docker compose build --print --ssh default --ssh myproject=./deploy_key 2>/dev/null | jq -c .target.app.ssh
["myproject=./deploy_key"]
$ docker compose build -q --ssh "a b" 2>&1; echo "exit $?"
invalid ssh key "a b"
exit 1
```

From the source (`cmd/compose/build.go`), which explains both:

```go
	if opts.ssh != "" {
		id, path, found := strings.Cut(opts.ssh, "=")
		if !found && id != "default" {
			return api.BuildOptions{}, fmt.Errorf("invalid ssh key %q", opts.ssh)
		}
```

- `opts.ssh` is one string. Cobra's string flag keeps the last value it was given.
- A value with no `=` must be `default`; anything else is `invalid ssh key`.
- The key from the flag is added to every service's `ssh` list, and its path is passed as written, `./deploy_key`, not made absolute like the paths in the file.

```quiz
id: ssh-flags
question: "You run `docker compose build --ssh default --ssh github=~/.ssh/id_ed25519`, and the file has no `ssh` key. Which SSH IDs does the build get?"
options:
  - text: "`github` only"
    correct: true
  - text: "`default` and `github`"
    why: "`--ssh` is a single-value flag: the second one replaces the first."
  - text: "`default` only"
    why: "The last value wins, not the first."
  - text: "None: two `--ssh` flags are an error"
    why: "Cobra accepts the repeated flag and keeps the last value."
explain: "Put several keys in `build.ssh` in the file. The flag carries one."
```

## cache_from and cache_to

A build reuses steps from its builder's local cache. `cache_to` exports that cache somewhere else, and `cache_from` imports it, so that a build on a fresh machine, such as a CI runner, can reuse the steps of an earlier build (the cache backends lesson). Both take the same entries as `docker buildx build --cache-from` and `--cache-to`:

- `type=registry,ref=<image>`: the cache as an image in a registry. In `cache_from`, a plain image name is short for this.
- `type=local,dest=<folder>` (export) and `type=local,src=<folder>` (import): an OCI layout in a folder.
- `type=inline`: in `cache_to` only, the cache written into the built image itself, to be imported by naming the image in `cache_from`.
- `type=gha`, `type=s3`, `type=azblob`: the other backends from the cache backends lesson.

The lab builder uses the `docker` driver, which exports registry and local caches only with the containerd image store, the default of Engine 29. A registry runs on `localhost:5000`.

The Dockerfile for this section writes a random number, so a step that ran again shows a new one:

```dockerfile
FROM busybox:1.37
RUN echo "layer $RANDOM" > /layer
CMD ["cat", "/layer"]
```

### An inline cache

The first file writes the cache into the image, and the image is pushed:

```yaml
services:
  app:
    image: localhost:5000/lab/cached:1
    build:
      context: .
      cache_to:
        - type=inline
```

```console runnable
$ docker compose build -q; echo "exit $?"
 Image localhost:5000/lab/cached:1 Building 
 Image localhost:5000/lab/cached:1 Built 
exit 0
$ docker compose run --rm -q app && docker compose push -q && echo pushed
layer 15589
 localhost:5000/lab/cached:1 Pushing 
 localhost:5000/lab/cached:1 Pushed 
pushed
$ docker compose down --rmi local >/dev/null 2>&1; docker builder prune -af >/dev/null; echo pruned
pruned
```

- `layer 15589`: the number this build's `RUN` step wrote.
- `docker compose down --rmi local` removes the image, and `docker builder prune -af` empties the builder's cache: the machine is now like a fresh one, and a normal build would run the step again.

The next file imports it, from the image by name, plus two sources that do not work here, the docs' own example list:

```yaml
services:
  app:
    image: localhost:5000/lab/cached:1
    build:
      context: .
      cache_from:
        - localhost:5000/lab/cached:1
        - type=local,src=./nothere
        - type=gha
```

```console runnable
$ docker compose --progress plain build 2>&1 | grep -E "importing cache|CACHED|RUN echo|ERROR|WARN|rror"
#5 importing cache manifest from localhost:5000/lab/cached:1
#7 [2/2] RUN echo "layer $RANDOM" > /layer
$ docker compose run --rm -q app
layer 15589
$ docker compose build --print 2>/dev/null | jq -c ".target.app | {\"cache-from\", \"cache-to\"}"
{"cache-from":["localhost:5000/lab/cached:1","type=local,src=./nothere","type=gha"],"cache-to":null}
```

- `importing cache manifest from localhost:5000/lab/cached:1`: BuildKit read the cache from the pushed image.
- `layer 15589`: the same number. The step's result came from the imported cache, not from running `$RANDOM` again.
- `./nothere` does not exist, and `type=gha` needs GitHub Actions' runtime variables. Both were skipped without a message, as the docs promise: "Unsupported caches are ignored and don't prevent you from building images."
- `--print` passes the entries as they are written, relative paths included.

### Local and registry exports

`cache_to` takes several exports. This file writes the cache to a folder and to a registry tag:

```console runnable
$ cat compose.yaml
services:
  app:
    image: localhost:5000/lab/cached:2
    build:
      context: .
      cache_to:
        - type=local,dest=./buildcache
        - type=registry,ref=localhost:5000/lab/cached:buildcache
$ docker compose --progress plain build 2>&1 | grep -v -E "^#[0-9]+ (sha256|transferring|DONE|resolve)|^$"
 Image localhost:5000/lab/cached:2 Building 
#1 [internal] load local bake definitions
#1 reading from stdin 624B done
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for docker.io/library/busybox:1.37
#4 [internal] load .dockerignore
#5 [1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#6 [2/2] RUN echo "layer $RANDOM" > /layer
#6 CACHED
#7 exporting to image
…
#7 naming to localhost:5000/lab/cached:2 done
#7 unpacking to localhost:5000/lab/cached:2 done
#8 exporting cache to registry
#8 preparing build cache for export done
#8 sending cache export done
#8 writing layer sha256:af820adcc158da1182aefa4259d1eb0a2e72416663faf00f6700f5415111974e done
#8 writing layer sha256:59bb704b7ecae7f6f4ee3128447851e8efc97c87ce8c9a4bf86015f188eccc63 done
#8 writing config sha256:fef9245bdb66bc238a50ca6ed19e92c07afd9cec2cc5be2c009e3cc95766e3cf done
#8 writing cache image manifest sha256:db8287e2712d72c5884962330a3937fc5af74b4f4f1d9847a3a72aff3b372f12 done
#9 exporting cache to client directory
#9 preparing build cache for export done
#9 sending cache export 0.0s done
#9 writing layer sha256:af820adcc158da1182aefa4259d1eb0a2e72416663faf00f6700f5415111974e 0.0s done
#9 writing layer sha256:59bb704b7ecae7f6f4ee3128447851e8efc97c87ce8c9a4bf86015f188eccc63 done
#9 writing config sha256:fef9245bdb66bc238a50ca6ed19e92c07afd9cec2cc5be2c009e3cc95766e3cf done
#9 writing cache image manifest sha256:db8287e2712d72c5884962330a3937fc5af74b4f4f1d9847a3a72aff3b372f12 done
#10 resolving provenance for metadata file
 Image localhost:5000/lab/cached:2 Built 
```

- `#6 CACHED`: the step came from the builder's own cache, filled by the previous section's import.
- `#8 exporting cache to registry`: the cache as an image, `localhost:5000/lab/cached:buildcache`. Two layers: busybox's and the `RUN` step's.
- `#9 exporting cache to client directory`: the same layers, written into `./buildcache` on your side. "Client" is Buildx, which receives the files from the builder.

What each export left:

```console runnable
$ ls buildcache; cat buildcache/index.json | jq -c ".manifests[0].annotations"
blobs
index.json
ingest
oci-layout
{"org.opencontainers.image.ref.name":"latest"}
$ curl -s localhost:5000/v2/lab/cached/tags/list
{"name":"lab/cached","tags":["1","buildcache"]}
```

- `blobs`, `index.json`, `oci-layout`: an OCI image layout, the format of the local cache. The cache's manifest is tagged `latest` inside it.
- `tags`: `1` is the image of the previous section, `buildcache` the new cache. The image `:2` was not pushed.

After `docker compose down --rmi local` and `docker builder prune -af` again, a file with `cache_from: [type=local,src=./buildcache]`:

```console runnable
$ docker compose --progress plain build 2>&1 | grep -v -E "^#[0-9]+ (sha256|transferring|DONE|resolve)|^$"
 Image localhost:5000/lab/cached:2 Building 
#1 [internal] load local bake definitions
#1 reading from stdin 559B done
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for docker.io/library/busybox:1.37
#4 [internal] load .dockerignore
#5 importing cache manifest from local:12368520464321570971
#5 inferred cache manifest type: application/vnd.oci.image.manifest.v1+json done
#6 [1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#7 [2/2] RUN echo "layer $RANDOM" > /layer
#7 extracting sha256:59bb704b7ecae7f6f4ee3128447851e8efc97c87ce8c9a4bf86015f188eccc63 done
#7 CACHED
…
 Image localhost:5000/lab/cached:2 Built 
$ docker compose run --rm -q app
layer 15589
```

- `importing cache manifest from local:12368520464321570971`: the folder, under a name BuildKit made up for it.
- `extracting sha256:59bb704b…`: the `RUN` step's layer, the same digest that `#8` and `#9` wrote, unpacked from the cache.

And the same once more with `cache_from: [localhost:5000/lab/cached:buildcache]`, the registry export by name:

```console runnable
$ docker compose --progress plain build 2>&1 | grep -E "importing|CACHED|RUN|ERROR"
#5 importing cache manifest from localhost:5000/lab/cached:buildcache
#7 [2/2] RUN echo "layer $RANDOM" > /layer
$ docker compose run --rm -q app
layer 15589
```

Three imports, three times `15589`: the step never ran again after the first build.

A common setup is `cache_from` and `cache_to` naming the same registry ref: each CI run imports the last run's cache and exports its own.

```quiz
id: cache-from-missing
question: "`cache_from` lists `type=local,src=./ci-cache`, and the folder does not exist on this machine. What does `docker compose build` do?"
options:
  - text: "Builds normally, with no message about the missing cache"
    correct: true
  - text: "Fails: the cache source cannot be read"
    why: "The docs and the capture agree: unsupported or missing caches are ignored."
  - text: "Creates the folder and exports the cache to it"
    why: "`cache_from` only imports. Exporting is `cache_to` with `dest`."
  - text: "Prints a warning and runs every step without any cache"
    why: "There is no warning, and the builder's own local cache is still used."
explain: "A cache source that is not there costs you the reuse, silently. Check the `importing cache manifest` line in a `--progress plain` build."
```

## additional_contexts

A build has one context, the folder or repository in `context`. `additional_contexts` gives it more, each under a name that the Dockerfile uses in `FROM` or `COPY --from` (the named build contexts lesson). A value can be:

- a folder, relative to the project folder or absolute,
- a git repository URL, with `#ref` and `:folder` like `context`,
- `docker-image://<image>`: an image, as if the name were an image in `FROM`,
- `service:<name>`: the image another service of the project builds, in the next section,
- `target:<name>`, `oci-layout://…`, `https://…`: the other forms `docker buildx build --build-context` takes.

This project uses three of them. The lab runs a git server on `127.0.0.1` with `git daemon` (the global options lesson did the same), serving a repository `tools` whose `main` branch has two commits, with the tag `v1` on the first:

```console runnable
$ cat app/Dockerfile compose.yaml
FROM busybox:1.37
COPY --from=resources data.txt /data.txt
COPY --from=tools sub/tool.txt /tool.txt
COPY --from=base /bin/busybox /copied-busybox
CMD ["sh", "-c", "cat /data.txt /tool.txt; ls -l /copied-busybox | awk '{print $5, $9}'"]
services:
  app:
    build:
      context: ./app
      additional_contexts:
        resources: ./res
        tools: git://127.0.0.1/tools
        base: docker-image://busybox:1.37
$ docker compose build -q && docker compose run --rm -q app
 Image ctx-app Building 
 Image ctx-app Built 
resource file
from git main, second commit
1119808 /copied-busybox
$ docker compose config --format json | jq -c .services.app.build.additional_contexts
{"base":"docker-image://busybox:1.37","resources":"/home/learner/lab/cb/ctx/res","tools":"git://127.0.0.1/tools"}
$ docker compose build --print 2>/dev/null | jq -c .target.app.contexts
{"base":"docker-image://busybox:1.37","resources":"/home/learner/lab/cb/ctx/res","tools":"git://127.0.0.1/tools"}
```

- `COPY --from=resources data.txt`: from the folder `./res`, next to `app`, outside the main context. Compose made the path absolute, and gave Bake read permission for it along with the context.
- `COPY --from=tools sub/tool.txt`: from the repository's default branch, `main`, at its last commit.
- `COPY --from=base /bin/busybox`: a file from the image `busybox:1.37`. 1119808 bytes is the size of the busybox binary.
- `contexts` in the Bake target: the same mapping.

The list form is `- NAME=VALUE`. Here with the git context pinned to the tag `v1`:

```yaml
      additional_contexts:
        - resources=./res
        - tools=git://127.0.0.1/tools#v1
        - base=docker-image://busybox:1.37
```

```console runnable
$ docker compose build -q && docker compose run --rm -q app
 Image ctx-app Building 
 Image ctx-app Built 
resource file
from git main
1119808 /copied-busybox
```

`from git main` is the file's text in the first commit, the one tagged `v1`.

The classic builder has no named contexts at all. The docs say that "Compose warns you if the image builder does not support additional contexts", but it refuses the build, as the next section shows.

## Building on another service's image

The "Build dependent images" page describes a common pattern: service `a` builds a base image, and service `b`'s Dockerfile starts `FROM` it. Its first version, run as written with a busybox base:

```console runnable
$ cat a.Dockerfile b.Dockerfile compose.yaml
FROM busybox:1.37
RUN echo "shared v1" > /shared
FROM service_a
CMD ["cat", "/shared"]
services:
  a:
    image: service_a
    build:
      dockerfile: a.Dockerfile
  b:
    image: service_b
    build:
      dockerfile: b.Dockerfile
$ docker compose build 2>&1 | grep -v -E "^#[0-9]+ (sha256|transferring|DONE|resolve)|^$|^ *[0-9]+ \|| --------|^$"; echo "exit ${PIPESTATUS[0]}"
 Image service_b Building 
 Image service_a Building 
#1 [internal] load local bake definitions
#1 reading from stdin 837B done
#2 [a internal] load build definition from a.Dockerfile
#3 [b internal] load build definition from b.Dockerfile
#4 [a internal] load metadata for docker.io/library/busybox:1.37
#5 [a internal] load .dockerignore
#6 [a 1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#7 [b internal] load metadata for docker.io/library/service_a:latest
#7 ...
#6 [a 1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#8 [a 2/2] RUN echo "shared v1" > /shared
#9 [a] exporting to image
…
#9 naming to docker.io/library/service_a:latest done
#9 unpacking to docker.io/library/service_a:latest done
#10 [a] resolving provenance for metadata file
#7 [b internal] load metadata for docker.io/library/service_a:latest
#7 ERROR: docker.io/library/service_a:latest: not found
------
 > [b internal] load metadata for docker.io/library/service_a:latest:
------
b.Dockerfile:1
--------------------
--------------------
target b: failed to solve: service_a: failed to resolve source metadata for docker.io/library/service_a:latest: docker.io/library/service_a:latest: not found
exit 1
```

- Both targets start at once, in one Bake run. Nothing tells Bake that `b` needs `a`.
- `#7 [b internal] load metadata for docker.io/library/service_a:latest`: `FROM service_a` is an image name, and BuildKit looks it up in the registry, Docker Hub, while `a` is still building.
- `#9 naming to docker.io/library/service_a:latest`: `a` finished, too late for `b`.
- `not found`: there is no `library/service_a` on Docker Hub.

The page says Compose v1 built one service after another, which made this work. In v5.5.1 it works only by accident, once `service_a` is in the image store. Running the same build again, then changing `a.Dockerfile` to write `shared v2` and building twice:

```console runnable
$ docker compose build -q && docker compose run --rm -q b
 Image service_b Building 
 Image service_a Building 
 Image service_a Built 
 Image service_b Built 
shared v1
$ docker compose build -q && docker compose run --rm -q b
 Image service_a Building 
 Image service_b Building 
 Image service_a Built 
 Image service_b Built 
shared v1
$ docker compose build -q && docker compose run --rm -q b
 Image service_a Building 
 Image service_b Building 
 Image service_b Built 
 Image service_a Built 
shared v2
```

- First: `service_a` exists from the failed build, so `b` builds, on it.
- Second, after the change: `a` builds `shared v2`, but `b` was built on the `service_a` that existed when the build started. `b` prints `shared v1`, and nothing warns you.
- Third: now `b` picks up v2, one build late.

The fix is to tell Compose about the dependency, with a `service:` context whose name is the one in `FROM`:

```yaml
services:
  a:
    image: service_a
    build:
      dockerfile: a.Dockerfile
  b:
    image: service_b
    build:
      dockerfile: b.Dockerfile
      additional_contexts:
        service_a: "service:a"
```

With `a.Dockerfile` changed to `v3`:

```console runnable
$ docker compose --progress plain build 2>&1 | grep -E "^#[0-9]+ \[|Image"
 Image service_a Building 
 Image service_b Building 
#1 [internal] load local bake definitions
#2 [b internal] load build definition from b.Dockerfile
#3 [a internal] load build definition from a.Dockerfile
#4 [a internal] load metadata for docker.io/library/busybox:1.37
#5 [b internal] load .dockerignore
#6 [a 1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#7 [a 2/2] RUN echo "shared v3" > /shared
#6 [b 1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#7 [b 2/2] RUN echo "shared v3" > /shared
#8 [b] exporting to image
#9 [a] exporting to image
#10 [b] resolving provenance for metadata file
#11 [a] resolving provenance for metadata file
 Image service_a Built 
 Image service_b Built 
$ docker compose run --rm -q b
shared v3
```

- There is no `load metadata for docker.io/library/service_a` any more: `FROM service_a` now means the context `service_a`.
- `[b 1/2] FROM …busybox` and `[b 2/2] RUN echo "shared v3"`: `a`'s steps appear under `b` too. `b` does not wait for `a`'s image; its build contains `a`'s build, and both share step `#7`, which ran once.
- `shared v3` in the first build after the change.

What Compose gives Bake, and what it does when you build `b` alone (after changing `a` to `v4`):

```console runnable
$ docker compose build b 2>&1 | grep Image; docker compose run --rm -q b
 Image service_b Building 
 Image service_a Building 
 Image service_b Built 
 Image service_a Built 
shared v4
$ docker compose build --print b 2>/dev/null | jq -c "{group: .group.default.targets, contexts: .target.b.contexts}"
{"group":["a","b"],"contexts":{"service_a":"target:a"}}
```

- `build b` built `a` too: Compose adds the services that a `service:` context names to the build.
- `"service_a":"target:a"`: Compose turned `service:a` into Bake's `target:a`, a context made from another target of the same Bake file. From the source (`pkg/compose/build_bake.go`):

```go
	for k, v := range contexts {
		if target, found := strings.CutPrefix(v, types.ServicePrefix); found {
			v = "target:" + targets[target]
		}
		ac[k] = v
	}
```

`targets[target]` is the target's name, with the `.` to `_` change of the previous lesson.

The classic builder builds `a`, then refuses `b`:

```console runnable
$ DOCKER_BUILDKIT=0 docker compose build -q b; echo "exit $?"
 Image service_a Building 
 Image service_a Building 
Sending build context to Docker daemon     307B
Step 1/3 : FROM busybox:1.37
 ---> bdf57e528e45
Step 2/3 : RUN echo "shared v4" > /shared
 ---> Running in a3fc7bf63546
 ---> Removed intermediate container a3fc7bf63546
 ---> bfbb6a855333
Step 3/3 : LABEL com.docker.compose.image.builder=classic
 ---> Running in ecb804ae7fe7
 ---> Removed intermediate container ecb804ae7fe7
 ---> 9445d7af1b7c
Successfully built 9445d7af1b7c
Successfully tagged service_a:latest
 Image service_a Built 
 Image service_a Built 
 Image service_b Building 
the classic builder doesn't support additional contexts; building with BuildKit requires the buildx Docker CLI plugin, and DOCKER_BUILDKIT must not be set to 0
exit 1
```

### Without image names

The page's last example drops `image`, and names the context anything, here `base_image`:

```yaml
services:
  a:
    build:
      dockerfile: a.Dockerfile
  b:
    build:
      dockerfile: b.Dockerfile
      additional_contexts:
        base_image: "service:a"
```

`b.Dockerfile` starts `FROM base_image`. The project folder is `dep`:

```console runnable
$ docker compose build -q && docker compose run --rm -q b
 Image dep-a Building 
 Image dep-b Building 
 Image dep-a Built 
 Image dep-b Built 
shared v4
$ docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^dep|service_'
dep-b:latest
dep-a:latest
```

The images are `dep-a` and `dep-b`, the usual `<project>-<service>`. The page's comment says `a`'s image "will be tagged `<project_name>_a`", with an underscore; that was Compose v1's naming.

The page's other advice holds and needs no Compose feature: when the shared part is only a few steps, put all services in one multi-stage Dockerfile and give each service its own `target` (the build section lesson).

```diagram compose-build-service-context
Without a service context, b's FROM service_a is looked up in the registry while a is still building. With additional_contexts service_a: "service:a", Compose passes target:a to Bake, b's build includes a's steps, and building b builds a too.
```

```quiz
id: dependent-stale
question: "`b.Dockerfile` has `FROM service_a`, and service `a` builds `image: service_a`. There is no `additional_contexts`. `service_a` exists locally from yesterday. You change `a.Dockerfile` and run `docker compose build`. What is `b` built on?"
options:
  - text: "Yesterday's `service_a`"
    correct: true
  - text: "Today's `service_a`, because Compose builds `a` first"
    why: "Compose builds every target in one Bake run, at the same time. `b` resolves `service_a` when it starts."
  - text: "Nothing: the build fails because `a` is still building"
    why: "It fails only when no `service_a` exists anywhere. Here an old one does."
  - text: "Docker Hub's `service_a`"
    why: "A local image of that name is used before the registry."
explain: "Declare the dependency with `additional_contexts: { service_a: \"service:a\" }`. Then `b`'s build includes `a`'s, in the same run."
```

## platforms

`platforms` lists the platforms to build the image for, in the `os/arch[/variant]` form of the platforms lesson. The node is `linux/arm64`, and Docker Desktop's emulation lets it build and run `linux/amd64` too. The Dockerfile prints what BuildKit tells it:

```console runnable
$ cat Dockerfile compose.yaml
FROM busybox:1.37
ARG TARGETPLATFORM BUILDPLATFORM
RUN echo "built on $BUILDPLATFORM for $TARGETPLATFORM, uname $(uname -m)" > /info
CMD ["cat", "/info"]
services:
  app:
    image: localhost:5000/lab/multi:1
    build:
      context: .
      platforms:
        - linux/amd64
        - linux/arm64
$ docker compose build -q; echo "exit $?"
 Image localhost:5000/lab/multi:1 Building 
 Image localhost:5000/lab/multi:1 Built 
exit 0
$ docker image inspect -f "{{.Architecture}}" localhost:5000/lab/multi:1; docker compose run --rm -q app
arm64
built on linux/arm64 for linux/arm64, uname aarch64
$ docker image ls --tree localhost:5000/lab/multi:1 2>&1 | head -8
IMAGE                        ID             DISK USAGE   CONTENT SIZE   EXTRA
localhost:5000/lab/multi:1   57100484f1b0       8.38MB         4.12MB        
├─ linux/amd64               d8d98326f2a4       2.21MB         2.21MB        
└─ linux/arm64               90a3adbb5c8d       6.16MB          1.9MB        

$ docker run --rm --platform linux/amd64 localhost:5000/lab/multi:1
built on linux/arm64 for linux/amd64, uname x86_64
```

- `ARG TARGETPLATFORM BUILDPLATFORM`: two of BuildKit's automatic arguments. `BUILDPLATFORM` is the builder's platform, `TARGETPLATFORM` the one this pass builds for.
- One tag, two images: the image store keeps an index with an image per platform, the `--tree` view. The containerd image store is what makes this possible; the older store keeps one platform per tag.
- `{{.Architecture}}` and `docker compose run`: without `--platform`, the Engine picks the node's own, `arm64`.
- `--platform linux/amd64`: the other image. It was built on `linux/arm64` for `linux/amd64`, and its `RUN` step ran under emulation, so `uname -m` said `x86_64`.

What Compose asked Bake for, and what `--push` sends:

```console runnable
$ docker compose build --print 2>/dev/null | jq -c ".target.app | {platforms, output}"
{"platforms":["linux/amd64","linux/arm64"],"output":["type=image,push=false"]}
$ docker compose build -q --push; echo "exit $?"
 Image localhost:5000/lab/multi:1 Building 
 Image localhost:5000/lab/multi:1 Built 
exit 0
$ crane manifest localhost:5000/lab/multi:1 2>/dev/null | jq -r ".manifests[] | [.platform.os, .platform.architecture, (.annotations[\"vnd.docker.reference.type\"] // \"image\")] | join(\" \")"
linux amd64 image
linux arm64 image
unknown unknown attestation-manifest
unknown unknown attestation-manifest
```

- `type=image,push=false`: with more than one platform, Compose asks for the `image` exporter instead of `docker`, the one used for a single platform, because only it writes an index. From the source (`pkg/compose/build_bake.go`):

```go
	push := options.Push && service.Image != ""
	switch {
	case options.Check:
		return nil, "lint"
	case len(service.Build.Platforms) > 1:
		return []string{fmt.Sprintf("type=image,push=%t", push)}, ""
	case push:
		return []string{"type=registry"}, ""
	default:
		return []string{"type=docker"}, ""
```

- `--push` turned it into `push=true`: the index went to the registry with both images, plus one attestation manifest per image, the provenance of the section after next.

### The service's platform

A service's own `platform` key picks the platform its containers run on. Without `build.platforms`, it is also the build's platform:

```yaml
services:
  app:
    image: localhost:5000/lab/multi:2
    platform: linux/amd64
    build:
      context: .
```

```console runnable
$ docker compose build --print 2>/dev/null | jq -c ".target.app.platforms"
["linux/amd64"]
$ docker compose build -q && docker compose run --rm -q app
 Image localhost:5000/lab/multi:2 Building 
 Image localhost:5000/lab/multi:2 Built 
built on linux/arm64 for linux/amd64, uname x86_64
```

The docs say both "When the `platforms` attribute is defined, Compose includes the service's platform", and that Compose reports an error "When the list is non-empty and does not contain the service's platform". The second is what happens. With the docs' own example, `platform: linux/amd64` and `platforms: [linux/arm64]`:

```console runnable
$ docker compose build -q; echo "exit $?"
service.build.platforms MUST include service.platform "linux/amd64": invalid compose project
exit 1
```

The docs' other error example, a platform that does not exist, `platforms: [linux/amd64, unsupported/unsupported]`:

```console runnable
$ docker compose build -q; echo "exit $?"
 Image localhost:5000/lab/multi:2 Building 
Dockerfile:1

--------------------

   1 | >>> FROM busybox:1.37

   2 |     ARG TARGETPLATFORM BUILDPLATFORM

   3 |     RUN echo "built on $BUILDPLATFORM for $TARGETPLATFORM, uname $(uname -m)" > /info

--------------------

failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: no match for platform in manifest: not found

exit 1
```

Compose checks nothing here. The error is BuildKit's, when it looks for an `unsupported/unsupported` image in busybox's index. A base image without `linux/arm64` would fail the same way on a real platform.

The classic builder has no multi-platform builds. With `platforms: [linux/amd64, linux/arm64]`:

```console runnable
$ DOCKER_BUILDKIT=0 docker compose build -q; echo "exit $?"
 Image plat-app Building 
the classic builder doesn't support multi-arch build; building with BuildKit requires the buildx Docker CLI plugin, and DOCKER_BUILDKIT must not be set to 0
exit 1
```

`DOCKER_DEFAULT_PLATFORM`, the variable that sets `docker run`'s default `--platform`, counts as a service `platform` when the service has none. It changes nothing when `build.platforms` is set, first command, and becomes the build's platform when it is not, the next two:

```console runnable
$ DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose build --print 2>/dev/null | jq -c ".target.app.platforms"
["linux/amd64","linux/arm64"]
$ DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose build --print 2>/dev/null | jq -c ".target.app.platforms"
["linux/amd64"]
$ DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose build -q && docker compose run --rm -q app
 Image plat-app Building 
 Image plat-app Built 
built on linux/arm64 for linux/amd64, uname x86_64
```

`docker compose run` had no `DOCKER_DEFAULT_PLATFORM`, and still ran the `amd64` image: it was the only one under that tag.

```quiz
id: build-platforms-service
question: "A service has `platform: linux/amd64` and `build.platforms: [linux/arm64]`. What does `docker compose build` do?"
options:
  - text: "Fails before building: `service.build.platforms MUST include service.platform`"
    correct: true
  - text: "Builds for `linux/arm64` and `linux/amd64`, adding the service's platform"
    why: "One sentence of the docs says so, but Compose refuses the project."
  - text: "Builds `linux/arm64` only, and `up` then fails to run it"
    why: "The check happens when the project is loaded, before any build."
  - text: "Builds `linux/amd64` only, ignoring `build.platforms`"
    why: "Neither key is ignored; the combination is refused."
explain: "The service's platform must be in the list. Add it, or remove `platform` from the service."
```

## privileged and entitlements

Some Dockerfile instructions need more than a normal build step has:

- `RUN --security=insecure`: runs the step like `docker run --privileged`, with every capability. BuildKit calls this the `security.insecure` entitlement.
- `RUN --network=host`: runs the step on the builder's network, the `network.host` entitlement.

Both must be asked for by the build and allowed by the builder. `build.entitlements` asks, and `build.privileged: true` is short for asking `security.insecure`. The docs: "`entitlements` defines extra privileged entitlements to be allowed during the build", and "`privileged` configures the service image to build with elevated privileges."

The first Dockerfile reads its own capabilities. `CapEff` is the mask of effective capabilities, in hexadecimal:

```dockerfile
FROM busybox:1.37
RUN --security=insecure grep CapEff /proc/self/status
```

Without `privileged`, BuildKit refuses the step before running anything:

```console runnable
$ docker compose --progress plain build 2>&1 | grep -v -E "^#[0-9]+ (sha256|transferring|DONE|resolve)|^$"; echo "exit ${PIPESTATUS[0]}"
 Image priv-app Building 
#1 [internal] load local bake definitions
#1 reading from stdin 468B done
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for docker.io/library/busybox:1.37
#4 [internal] load .dockerignore
failed to solve: failed to load LLB: security.insecure is not allowed
exit 1
```

LLB is BuildKit's build graph. The step in it wants `security.insecure`, and the build did not ask for it.

With `privileged: true` in `build`:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -v -E "^#[0-9]+ (sha256|transferring|DONE|resolve)|^$"; echo "exit ${PIPESTATUS[0]}"
 Image priv-app Building 
#1 [internal] load local bake definitions
#1 reading from stdin 553B done
failed to solve: granting entitlement security.insecure is not allowed by build daemon configuration
exit 1
$ docker compose --progress plain build --print 2>/dev/null | jq -c .target.app.entitlements
["security.insecure"]
```

The build asked this time, and the builder said no: "build daemon configuration" is the configuration of the BuildKit inside the Engine. What Compose did with `privileged`, from the source:

```go
func bakeEntitlements(buildConfig types.BuildConfig) ([]string, bool) {
	entitlements := buildConfig.Entitlements
	privileged := slices.Contains(buildConfig.Entitlements, "security.insecure")
	if buildConfig.Privileged {
		entitlements = append(entitlements, "security.insecure")
		privileged = true
	}
	return entitlements, privileged
}
```

and, in `bakeArgs`, which builds the `buildx bake` command line:

```go
	if bake.privileged {
		args = append(args, "--allow", "security.insecure")
	}
```

- `privileged: true` and `entitlements: [security.insecure]` do the same thing.
- `--allow security.insecure` is Bake's own permission, the one Bake would otherwise ask you for. Compose grants it without asking. It is added for the whole Bake run if any one service is privileged.

```diagram compose-build-entitlements
A privileged build step needs two things: the build asks for the entitlement, and the builder allows it. Each missing half has its own error.
```

### Allowing it on the builder

The Engine's builder is configured in `daemon.json`, under `builder.entitlements`. Its keys are `network-host`, `security-insecure` and `device` (from the source of `moby`'s `BuilderEntitlements`). With `security-insecure` turned on, and the Engine restarted (`sandbox-dockerd` is this course's helper that restarts the node's Engine, as in the build garbage collection lesson):

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"],
  "builder": {"entitlements": {"security-insecure": true}}
}
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR|rror"; echo "exit ${PIPESTATUS[0]}"
#6 0.071 CapEff:	000001ffffffffff
exit 0
```

`000001ffffffffff` has 41 bits set: every capability of this kernel, the 41st being `CAP_CHECKPOINT_RESTORE`. For comparison, a normal step (`RUN grep CapEff /proc/self/status`, no `--security`), then a normal and a privileged container:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.215 CapEff:	00000000a80425fb
$ docker run --rm busybox:1.37 grep CapEff /proc/self/status; docker run --rm --privileged busybox:1.37 grep CapEff /proc/self/status
Unable to find image 'busybox:1.37' locally
1.37: Pulling from library/busybox
Digest: sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
Status: Downloaded newer image for busybox:1.37
CapEff:	00000000a80425fb
CapEff:	000001ffffffffff
```

A normal build step has the same 14 capabilities as a normal container, `00000000a80425fb`, and `--security=insecure` gives it what `docker run --privileged` gives.

The builder's permission alone is not enough. Without `privileged` in `compose.yaml`, on the same Engine:

```console runnable
$ docker compose build -q 2>&1 | grep -v "^ *$"; echo "exit ${PIPESTATUS[0]}"
 Image priv-app Building 
failed to solve: failed to load LLB: security.insecure is not allowed
exit 1
```

The other way is a builder of your own. A `docker-container` builder takes BuildKit's flags at creation, and `--allow-insecure-entitlement` allows an entitlement (the builders lesson):

```console runnable
$ docker buildx create --name labbuilder --driver docker-container --buildkitd-flags '--allow-insecure-entitlement security.insecure --allow-insecure-entitlement network.host'
labbuilder
$ docker buildx inspect --bootstrap labbuilder 2>&1 | grep -E "^Name|^Driver|Status|BuildKit|Platforms"
Name:          labbuilder
Driver:        docker-container
Name:                  labbuilder0
Status:                running
BuildKit daemon flags: --allow-insecure-entitlement security.insecure --allow-insecure-entitlement network.host
BuildKit version:      v0.32.2
Platforms:             linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386, linux/arm/v7, linux/arm/v6
$ docker compose --progress plain build --builder labbuilder --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR|rror|WARN"
#6 0.042 CapEff:	000001ffffffffff
$ BUILDX_BUILDER=labbuilder docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR|rror"
#6 0.041 CapEff:	000001ffffffffff
$ docker compose build -q --builder nosuch; echo "exit $?"
 Image priv-app Building 
no builder "nosuch" found

exit 1
```

- `--builder labbuilder`: `docker compose build`'s flag, passed on to `buildx bake --builder`.
- `BUILDX_BUILDER=labbuilder`: Buildx's variable, which Bake reads because Compose runs it with your environment.
- `BuildKit version: v0.32.2`: the `moby/buildkit:buildx-stable-1` image the builder runs, not the Engine's BuildKit. That tag moves, so your own reading will be a later version; the point that holds is which BuildKit is which ([[buildkit-builds]]).

With the `docker-container` driver, the image is still loaded into the Engine's image store afterwards, as `priv-app`.

### network.host

The second Dockerfile lists the network interfaces that a `RUN --network=host` step sees:

```dockerfile
FROM busybox:1.37
RUN --network=host ip -o addr | awk "{print \$2}" | sort -u | tr "\n" " "
```

Without `entitlements`, the build fails like the insecure step did:

```console runnable
$ docker compose build -q; echo "exit $?"
 Image priv-app Building 
failed to solve: failed to load LLB: network.host is not allowed

exit 1
```

With `entitlements: [network.host]`, the step runs on the node's network, with its interfaces: `docker0`, the node's `eth0`, and a container's `veth` end:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -4
#6 0.040 docker0 eth0 lo veth255eb6f 
```

Unlike `security.insecure`, the Engine's builder allows `network.host` by default, and Compose passes no `--allow network.host` to Bake. Bake checks what the builder allows; when the Engine sets `"network-host": false`, Bake stops and asks for its own permission, which Compose never gives:

```console runnable
$ sudo sandbox-dockerd restart && docker compose build -q --no-cache 2>&1 | grep -v "^ *$"; echo "exit ${PIPESTATUS[0]}"
 Image priv-app Building 
Your build is requesting privileges for following possibly insecure capabilities:
 - Running build containers that can access host network
Pass "--allow=network.host" to grant requested privileges.
Your full command with requested privileges:
/usr/libexec/docker/cli-plugins/docker-buildx bake --allow=network.host --file - --progress rawjson --metadata-file /tmp/compose-build-metadataFile-e29fcb11-70c9-4a28-9bc6-a1465a700e74.json --allow fs.read=/home/learner/lab/cb/priv --progress=quiet
additional privileges requested
exit 1
```

- The message is Bake's. "Your full command" shows how Compose runs Bake: the `--file -`, `--progress rawjson` and `--metadata-file` of the build section lesson, the `--allow fs.read` for the context, and `--progress=quiet` for `-q`.
- There is no way to pass `--allow=network.host` through Compose. Allow `network.host` on the builder.

A name that is not an entitlement, `entitlements: [nothing.real]`:

```console runnable
$ docker compose build -q; echo "exit $?"
 Image priv-app Building 
failed to solve: unknown entitlement nothing.real

exit 1
```

```quiz
id: build-privileged
question: "A Dockerfile has `RUN --security=insecure …`. The service has `build.privileged: true`, and the build fails with `granting entitlement security.insecure is not allowed by build daemon configuration`. What is missing?"
options:
  - text: "The builder's permission: `builder.entitlements.security-insecure` in `daemon.json`, or a builder created with `--allow-insecure-entitlement security.insecure`"
    correct: true
  - text: "`entitlements: [security.insecure]` next to `privileged: true`"
    why: "`privileged: true` already adds it; the two are the same request."
  - text: "`--allow security.insecure` on `docker compose build`"
    why: "There is no such flag on Compose, and Compose already passes it to Bake."
  - text: "`privileged: true` on the service, next to `build`"
    why: "The service's `privileged` is for its containers, not for its build."
explain: "The build asks, the builder allows. The error names the builder's configuration, so the request was made and refused."
```

## provenance and sbom

An attestation is a signed-off statement stored next to an image, in the same index (the provenance and SBOM lessons of the supply chain module). BuildKit writes two kinds:

- **provenance**: how the image was built. The docs: "`provenance` configures the builder to add a provenance attestation to the published image", with `mode` for "the level of detail".
- **SBOM**: what is inside the image, the list of packages. For `sbom`, the docs copy the same sentence, "configures the builder to add a provenance attestation", and link both to the SLSA provenance **v0.2** schema. The SBOM is an SPDX document, and the provenance BuildKit writes is SLSA **v1**, as the output below shows.

Each value becomes an `attest` entry in the Bake target. With one service for every form:

```yaml
services:
  p_true:
    build: { context: ., provenance: true }
  p_false:
    build: { context: ., provenance: false }
  p_min:
    build: { context: ., provenance: mode=min }
  s_true:
    build: { context: ., sbom: true }
  s_false:
    build: { context: ., sbom: false }
  none:
    build: .
```

```console runnable
$ docker compose build --print 2>/dev/null | jq -c ".target | map_values(.attest)"
{"none":null,"p_false":["type=provenance,disabled=true"],"p_min":["type=provenance,mode=min"],"p_true":["type=provenance"],"s_false":["type=sbom,disabled=true"],"s_true":["type=sbom"]}
```

From the source:

```go
func appendAttest(attests []string, attestType, value string) []string {
	switch value {
	case "":
	case "true":
		attests = append(attests, "type="+attestType)
	case "false":
		attests = append(attests, "type="+attestType+",disabled=true")
	default:
		attests = append(attests, fmt.Sprintf("type=%s,%s", attestType, value))
	}
	return attests
}
```

- No key, `none`, asks for nothing, and the builder does its default: a `mode=min` provenance, no SBOM.
- `false` does not leave the attestation out; it asks for it with `disabled=true`, which is the only way to switch off the default provenance.
- Any other string is passed after `type=provenance,` or `type=sbom,`. The docs' `sbom: generator=docker/scout-sbom-indexer:latest` becomes `type=sbom,generator=docker/scout-sbom-indexer:latest`: BuildKit would run that image to make the SBOM, instead of its own scanner. From `--print`, with services `default` (no key), `max` (`sbom: true`) and `scout` (the docs' generator):

```console runnable
$ docker compose build --print 2>/dev/null | jq -c ".target | map_values(.attest)"
{"default":null,"max":["type=sbom"],"scout":["type=sbom,generator=docker/scout-sbom-indexer:latest"]}
```

### What the images carry

Three services, each pushed to the lab registry:

```console runnable
$ cat compose.yaml
services:
  default:
    image: localhost:5000/lab/att:default
    build: .
  off:
    image: localhost:5000/lab/att:off
    build:
      context: .
      provenance: false
  max:
    image: localhost:5000/lab/att:max
    build:
      context: .
      provenance: mode=max
      sbom: true
$ docker compose build --print 2>/dev/null | jq -c ".target | map_values(.attest)"
{"default":null,"max":["type=provenance,mode=max","type=sbom"],"off":["type=provenance,disabled=true"]}
$ docker compose build -q && docker compose push -q && echo pushed
 Image localhost:5000/lab/att:off Building 
 Image localhost:5000/lab/att:max Building 
 Image localhost:5000/lab/att:default Building 
 Image localhost:5000/lab/att:default Built 
 Image localhost:5000/lab/att:max Built 
 Image localhost:5000/lab/att:off Built 
 localhost:5000/lab/att:off Pushing 
 localhost:5000/lab/att:default Pushing 
 localhost:5000/lab/att:max Pushing 
 localhost:5000/lab/att:off Pushed 
 localhost:5000/lab/att:default Pushed 
 localhost:5000/lab/att:max Pushed 
pushed
```

`att` is a shell function of this lab. It reads a tag's index with `crane`, finds the manifests marked `attestation-manifest`, and prints the predicate type of each of their layers, which says what kind of statement the layer holds:

```bash runnable
att() { crane manifest localhost:5000/lab/att:$1 | jq -r '.manifests[] | select(.annotations["vnd.docker.reference.type"]=="attestation-manifest") | .digest' | while read d; do crane manifest localhost:5000/lab/att@$d | jq -r '.layers[].annotations["in-toto.io/predicate-type"]'; done; }
```

```console runnable
$ for t in default off max; do echo "== $t: $(crane manifest localhost:5000/lab/att:$t | jq -r .mediaType)"; att $t; done
== default: application/vnd.oci.image.index.v1+json
https://slsa.dev/provenance/v1
== off: application/vnd.oci.image.manifest.v1+json
jq: error (at <stdin>:20): Cannot iterate over null (null)
== max: application/vnd.oci.image.index.v1+json
https://spdx.dev/Document
https://slsa.dev/provenance/v1
```

- `default`: an index, holding the image and one attestation, a SLSA v1 provenance. Every normal build has it; the `exporting attestation manifest` and `exporting manifest list` lines of any build's output are this.
- `off`: a plain image manifest, not an index. There is no list of manifests for `att` to read, hence `jq`'s error.
- `max`: both, an SPDX SBOM and the provenance.

What is in the SBOM, read with `imagetools inspect`, whose `.SBOM.SPDX` is the SPDX document (the imagetools lesson). This `max` has `sbom: true` alone, and still gets its default provenance:

```console runnable
$ docker compose build -q max && docker compose push -q max && att max
 Image localhost:5000/lab/att:max Building 
 Image localhost:5000/lab/att:max Built 
 localhost:5000/lab/att:max Pushing 
 localhost:5000/lab/att:max Pushed 
https://spdx.dev/Document
https://slsa.dev/provenance/v1
$ docker buildx imagetools inspect localhost:5000/lab/att:max --format '{{json .SBOM}}' | jq -c 'keys, (.SPDX | keys)'
["SPDX"]
["SPDXID","creationInfo","dataLicense","documentNamespace","files","name","packages","relationships","spdxVersion"]
$ docker buildx imagetools inspect localhost:5000/lab/att:max --format '{{json .SBOM.SPDX}}' | jq -c '.packages[] | {name, versionInfo, SPDXID}'
{"name":"busybox","versionInfo":"1.37.0","SPDXID":"SPDXRef-Package-binary-busybox-e3afadc545b2ba55"}
{"name":"sbom","versionInfo":null,"SPDXID":"SPDXRef-DocumentRoot-Directory-sbom"}
$ docker buildx imagetools inspect localhost:5000/lab/att:max --format '{{json .SBOM.SPDX}}' | jq -c '.creationInfo.creators, .name'
["Organization: Anchore, Inc","Tool: syft-v1.51.0","Tool: buildkit-v0.33.0"]
"sbom"
```

- `busybox` `1.37.0`: `Package-binary`, found by reading the `/bin/busybox` file itself, since the image has no package manager database.
- `sbom`: the document's root, the directory that was scanned, not a package.
- `creators`: the scanner is Syft v1.51.0, Anchore's tool, run by BuildKit v0.33.0.

### mode=min and mode=max

Both modes write a provenance; `max` puts more in it. A second project gives both services the build argument `GIT_COMMIT: cdc3b19`, with `provenance: mode=max` on `max` only:

```yaml
services:
  default:
    image: localhost:5000/lab/att:default
    build:
      context: .
      args:
        GIT_COMMIT: cdc3b19
  max:
    image: localhost:5000/lab/att:max
    build:
      context: .
      provenance: mode=max
      args:
        GIT_COMMIT: cdc3b19
```

`prov` is `att`'s sibling: it downloads the provenance layer's blob, the JSON statement itself:

```bash runnable
prov() { crane manifest localhost:5000/lab/att:$1 | jq -r '.manifests[] | select(.annotations["vnd.docker.reference.type"]=="attestation-manifest") | .digest' | while read d; do crane manifest localhost:5000/lab/att@$d | jq -r '.layers[] | select(.annotations["in-toto.io/predicate-type"]=="https://slsa.dev/provenance/v1") | .digest' | while read l; do crane blob localhost:5000/lab/att@$l; done; done; }
```

```console runnable
$ prov default | jq -c '.predicate.buildDefinition.externalParameters.request.args, (.predicate.buildDefinition | keys), (.predicate.runDetails.metadata | keys)'
{"local-sessionid:context":"vafsbf5s4i525u558sv5uxmzj","local-sessionid:dockerfile":"vafsbf5s4i525u558sv5uxmzj"}
["buildType","externalParameters","internalParameters","resolvedDependencies"]
["buildkit_completeness","buildkit_metadata","finishedOn","invocationId","startedOn"]
$ prov max | jq -c '.predicate.buildDefinition.externalParameters.request.args, (.predicate.buildDefinition | keys), (.predicate.runDetails.metadata | keys)'
{"build-arg:GIT_COMMIT":"cdc3b19","label:com.docker.compose.project":"att","label:com.docker.compose.service":"max","label:com.docker.compose.version":"5.5.1","local-sessionid:context":"vafsbf5s4i525u558sv5uxmzj","local-sessionid:dockerfile":"vafsbf5s4i525u558sv5uxmzj"}
["buildType","externalParameters","internalParameters","resolvedDependencies"]
["buildkit_completeness","buildkit_metadata","finishedOn","invocationId","startedOn"]
$ prov default | jq -c '.predicate.buildDefinition.internalParameters | keys'
["builderPlatform","dockerfileVersion"]
$ prov max | jq -c '.predicate.buildDefinition.internalParameters | keys'
["buildConfig","builderPlatform","dockerfileVersion"]
```

- `request.args`: the build's options. `min` keeps only the session IDs of the two local sources, the context and the Dockerfile. `max` adds every build argument and label: `GIT_COMMIT` and the three project labels of the build section lesson. A secret passed as an argument would be written here, in a statement pushed with the image.
- `internalParameters.buildConfig`: `max` only. It is the whole build graph, the LLB.

### The --provenance and --sbom flags

`docker compose build` has both, with the same values. They go to Bake's command line, not into the Bake file, so `--print` does not show them:

```console runnable
$ docker compose build --print --provenance=false --sbom=true 2>/dev/null | jq -c ".target | map_values(.attest)"
{"default":null,"max":["type=provenance,mode=max","type=sbom"],"off":["type=provenance,disabled=true"]}
```

They win over the file. `--provenance=false` on the service whose file says `mode=max`:

```console runnable
$ docker compose build -q --provenance=false max && docker compose push -q max && crane manifest localhost:5000/lab/att:max | jq -r .mediaType
 Image localhost:5000/lab/att:max Building 
 Image localhost:5000/lab/att:max Built 
 localhost:5000/lab/att:max Pushing 
 localhost:5000/lab/att:max Pushed 
application/vnd.oci.image.manifest.v1+json
```

A plain manifest: no provenance at all. And `--sbom=true` on a service with no `sbom` key adds an SBOM that `--print` does not show:

```console runnable
$ docker compose build -q --sbom=true default && docker compose push -q default && att default
 Image localhost:5000/lab/att:default Building 
 Image localhost:5000/lab/att:default Built 
 localhost:5000/lab/att:default Pushing 
 localhost:5000/lab/att:default Pushed 
https://spdx.dev/Document
https://slsa.dev/provenance/v1
$ docker compose build --print --sbom=true default 2>/dev/null | jq -c .target.default.attest
null
```

```quiz
id: build-provenance-false
question: "A service has no `provenance` key. What does its pushed image carry, and how do you push it with no attestation at all?"
options:
  - text: "A `mode=min` SLSA provenance; set `provenance: false`, which Compose passes as `type=provenance,disabled=true`"
    correct: true
  - text: "Nothing; attestations are added only when `provenance: true` is set"
    why: "The builder adds a `mode=min` provenance by default. No key means Compose asks for nothing, and the default applies."
  - text: "A provenance and an SBOM; remove both keys to push without them"
    why: "The SBOM is not a default. And removing the keys keeps the default provenance."
  - text: "A SLSA v0.2 provenance, as the docs link; set `sbom: false`"
    why: "BuildKit writes SLSA v1. `sbom: false` switches off the SBOM, not the provenance."
explain: "`attest: null` in `--print` means the builder's defaults. Only `false` sends `disabled=true`."
```

## The flags of docker compose build

`docker compose build --help` lists 14 flags. `grep` keeps the first line of each, so two descriptions are cut short:

```console runnable
$ docker compose build --help | grep -E "^ +-"
      --build-arg stringArray   Set build-time variables for services
      --builder string          Set builder to use
      --check                   Check build configuration
      --dry-run                 Execute command in dry run mode
  -m, --memory bytes            Set memory limit for the build container.
      --no-cache                Do not use cache when building the image
      --print                   Print equivalent bake file
      --provenance string       Add a provenance attestation
      --pull                    Always attempt to pull a newer version of
      --push                    Push service images
  -q, --quiet                   Suppress the build output
      --sbom string             Add a SBOM attestation
      --ssh string              Set SSH authentications used when
      --with-dependencies       Also build dependencies (transitively)
```

| Flag | What it does | Where |
| --- | --- | --- |
| `--build-arg KEY=VALUE` | A build argument for every service; wins over `args` | the build section lesson |
| `--builder NAME` | The Buildx builder; same as `BUILDX_BUILDER` | privileged and entitlements, above |
| `--check` | Runs the Dockerfile checks instead of building | below |
| `--dry-run` | Shows what would be built, builds nothing | below |
| `-m`, `--memory` | Memory limit of the `RUN` containers; only the classic builder applies it | the build section lesson |
| `--no-cache` | No cache for any step; same as `no_cache: true` | the build section lesson |
| `--print` | Prints the Bake definition, builds nothing | the build section lesson |
| `--provenance`, `--sbom` | Attestations, over the file's keys | provenance and sbom, above |
| `--pull` | Pulls the `FROM` images again; same as `pull: true` | the build section lesson |
| `--push` | Pushes each image that has an `image` name | below |
| `-q` | No build output; the Bake output is not shown | the build section lesson |
| `--ssh` | One SSH entry added to every service's `ssh`; given twice, the last wins | ssh, above |
| `--with-dependencies` | Builds the services the named ones depend on | below |

The rest of this section runs the ones no other section ran, in this project:

```console runnable
$ cat compose.yaml
services:
  web:
    build: .
    depends_on: [api]
  api:
    build: .
    depends_on: [db]
  db:
    image: busybox:1.37
  lint:
    build:
      context: .
      dockerfile: bad.Dockerfile
    profiles: [lint]
```

### --with-dependencies

```console runnable
$ docker compose build web 2>&1 | grep Image
 Image flags-web Building 
 Image flags-web Built 
$ docker compose build --with-dependencies web 2>&1 | grep Image
 Image flags-web Building 
 Image flags-api Building 
 Image flags-api Built 
 Image flags-web Built 
$ docker compose build db; echo "exit $?"
time="2026-09-30T04:50:44Z" level=warning msg="No services to build"
exit 0
```

- `build web` builds `web` only, although it `depends_on` `api`: `depends_on` is about starting order, not builds.
- `--with-dependencies` follows `depends_on`, and every level below (`transitively`): `api`, then `db`, which has no `build` and is skipped.
- `db` alone: nothing to build is a warning, and exit status 0.

The one case where Compose adds a service without the flag is a `service:` context, which `build b` showed earlier.

### --check

`bad.Dockerfile` breaks two of the Dockerfile checks, and copies a file that does not exist:

```dockerfile
FROM busybox:1.37 as base
ENV key=value
COPY nothere /x
```

A build fails on the missing file. `--check` does not build, it only runs the checks (the build checks lesson):

```console runnable
$ docker compose build lint 2>&1 | grep -v "^ *$" | tail -3
   4 |     
--------------------
failed to solve: failed to compute cache key: failed to calculate checksum of ref r52i1w68vew9w7duiybsvygsu::rrdst5uq5q2w0muhrqo94wgh8: "/nothere": not found
$ docker compose build --check lint; echo "exit $?"
 Image flags-lint Building 
#1 [internal] load local bake definitions
lint

Check complete, 2 warnings have been found!

WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
/home/learner/lab/cb/flags/bad.Dockerfile:1
--------------------
   1 | >>> FROM busybox:1.37 as base
   2 |     ENV key=value
   3 |     COPY nothere /x
--------------------

WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ENV "key")
/home/learner/lab/cb/flags/bad.Dockerfile:2
--------------------
   1 |     FROM busybox:1.37 as base
   2 | >>> ENV key=value
   3 |     COPY nothere /x
   4 |     
--------------------
#1 reading from stdin 453B done
#1 DONE 0.0s
…
failed to execute bake: exit status 1
exit 1
$ docker compose build --check web; echo "exit $?"
 Image flags-web Building 
#1 [internal] load local bake definitions
web

Check complete, no warnings found.
#1 reading from stdin 788B done
…
 Image flags-web Built 
exit 0
$ docker compose build --print --check lint 2>/dev/null | jq -c .target.lint.call
"lint"
```

- `lint` is named on the command line, so its profile is switched on (the profiles lesson).
- `FromAsCasing`: `FROM` in capitals, `as` in small letters. `SecretsUsedInArgOrEnv`: a variable named `key` looks like a secret to the check.
- No word about `/nothere`: the checks read the Dockerfile, they do not run it.
- Two warnings make `--check` fail, `failed to execute bake: exit status 1`, and exit 1. A clean Dockerfile exits 0.
- `Image flags-web Built`: Compose prints its usual events, though nothing was built.
- `"call": "lint"`: the Bake target asks for the check instead of a build. From the source, it is the first case of `bakeOutputs`, before any output: `case options.Check: return nil, "lint"`.

### --dry-run

```console runnable
$ docker compose --dry-run build web 2>&1; echo "exit $?"
 Image flags-web Building 
 api ==> ==> writing image dryRun-a033a528b603fed46f861d4b3542c417b99d41c8 
 api ==> ==> naming to flags-api 
 web ==> ==> writing image dryRun-ca84d1343b96baa8137c943ed1860e522cacb238 
 web ==> ==> naming to flags-web 
 Image api Built 
 Image web Built 
exit 0
```

`--dry-run` is the global flag of the global options lesson. The dry run lists `api` next to `web`, which the real `build web` did not build: it follows `depends_on`, as if `--with-dependencies` were set. The `dryRun-…` IDs are made up.

### Hidden flags

Four flags of Compose v1 are still accepted and do nothing: `--parallel`, `--compress`, `--force-rm` and `--no-rm`. The source (`cmd/compose/build.go`) defines them with `DEPRECATED` in their help, hides them, and never reads them:

```go
	flags.Bool("parallel", true, "Build images in parallel. DEPRECATED")
	flags.MarkHidden("parallel") //nolint:errcheck
	flags.Bool("compress", true, "Compress the build context using gzip. DEPRECATED")
	flags.MarkHidden("compress") //nolint:errcheck
	flags.Bool("force-rm", true, "Always remove intermediate containers. DEPRECATED")
	flags.MarkHidden("force-rm") //nolint:errcheck
```

`--no-rm` is the same, a few lines below. The global `docker compose --parallel`, which limits parallel work, is another flag; `build --parallel` does not set it.


```console runnable
$ docker compose build -q --parallel --compress --force-rm --no-rm web; echo "exit $?"
 Image flags-web Building 
 Image flags-web Built 
exit 0
```

### --push

`--push` sends each built image to its registry, and keeps it in the image store too:

```console runnable
$ cat compose.yaml
services:
  app:
    image: localhost:5000/lab/upb:1
    build: .
$ docker compose build -q --push && echo "exit $?"
 Image localhost:5000/lab/upb:1 Building 
 Image localhost:5000/lab/upb:1 Built 
exit 0
$ docker images --format '{{.Repository}}:{{.Tag}}' | grep upb; crane ls localhost:5000/lab/upb
localhost:5000/lab/upb:1
1
```

A service without `image` has no name to push to. The docs say that Compose skips it and "warns you about the missing `image` attribute". It skips it, without a warning. With `withimg` naming `localhost:5000/lab/pushx:1` and `noimg` having only `build`:

```console runnable
$ docker compose build --print --push 2>/dev/null | jq -c ".target | map_values(.output)"
{"noimg":["type=docker"],"withimg":["type=registry"]}
$ docker compose build --push 2>&1 | grep -v -E "^#|^$"; echo "exit ${PIPESTATUS[0]}"
 Image localhost:5000/lab/pushx:1 Building 
 Image pushx-noimg Building 
 Image pushx-noimg Built 
 Image localhost:5000/lab/pushx:1 Built 
exit 0
$ curl -s localhost:5000/v2/_catalog; docker images --format "{{.Repository}}:{{.Tag}}" | grep -E "pushx"
{"repositories":["lab/pushx"]}
pushx-noimg:latest
localhost:5000/lab/pushx:1
```

- `type=registry` for the one with a name, `type=docker` (load into the image store) for the other: the `push := options.Push && service.Image != ""` line of `bakeOutputs`.
- No message, exit 0, and `pushx-noimg` only on this machine.

```quiz
id: build-with-deps
question: "`web` has `build` and `depends_on: [api]`, and `api` has `build`. What does `docker compose build web` build?"
options:
  - text: "`web` only"
    correct: true
  - text: "`api`, then `web`"
    why: "That is `build --with-dependencies web`, or `--dry-run`'s listing."
  - text: "`web`, and `api` only if its image is missing"
    why: "`build` never looks at what exists; `depends_on` is not followed at all without the flag."
  - text: "Every service with `build`"
    why: "Naming a service limits the build to it."
explain: "`depends_on` orders containers. Builds follow it only with `--with-dependencies`; a `service:` context is the other way to pull a service into a build."
```

## Practice

```command
id: build-check
question: "Run the Dockerfile checks for every service of the project, without building any image."
accept:
  - docker compose build --check
pattern: '^docker compose build --check$'
placeholder: docker compose build …
```

```task
id: api-build-advanced
title: Build the api with a secret, a second context and a cache export
goal: |
  In `~/lab/cbk2/api`, the Dockerfile needs two things `compose.yaml` does not give it yet:

  - a build secret with the id `npm_token`, read by a `RUN` step (`required=true`),
  - a named context `shared`, from which it copies `version.txt`. The folder is `~/lab/cbk2/shared`, next to the project folder.

  `.env` sets `NPM_TOKEN=labtoken`. `compose.yaml` only has `image: lab/api:1` and `build: .`, and the build fails.

  Change `compose.yaml` so that:

  - the secret `npm_token` takes its value from the variable `NPM_TOKEN`, without writing `labtoken` in `compose.yaml`,
  - the context `shared` is the folder `../shared`,
  - the build exports its cache to the folder `./cache`, in the local cache format.

  Then build it. The token must not end up in the image's history or environment.
setup: |
  docker rmi -f lab/api:1 >/dev/null 2>&1
  rm -rf /home/learner/lab/cbk2/api /home/learner/lab/cbk2/shared && mkdir -p /home/learner/lab/cbk2/api /home/learner/lab/cbk2/shared
  echo "shared 1.4" > /home/learner/lab/cbk2/shared/version.txt
  cat > /home/learner/lab/cbk2/api/Dockerfile <<'EOF'
  FROM busybox:1.37
  COPY --from=shared version.txt /version.txt
  RUN --mount=type=secret,id=npm_token,env=NPM_TOKEN,required=true \
      echo "token has ${#NPM_TOKEN} characters" > /auth
  CMD ["cat", "/version.txt", "/auth"]
  EOF
  printf 'NPM_TOKEN=labtoken\n' > /home/learner/lab/cbk2/api/.env
  printf 'services:\n  api:\n    image: lab/api:1\n    build: .\n' > /home/learner/lab/cbk2/api/compose.yaml
hints:
  - "The secret is declared twice: under the top-level `secrets` with `environment: NPM_TOKEN`, and listed under `build.secrets`."
  - "`additional_contexts` maps the name in `COPY --from=shared` to a folder, relative to the project folder."
  - "`cache_to` takes a list: `type=local,dest=./cache`."
  - "`docker compose build --print` shows the `secret`, `contexts` and `cache-to` Compose passes to Bake."
checks:
  - name: The image has the shared file and saw the 8-character token
    run: docker run --rm --pull never lab/api:1 2>&1
    expect: |-
      shared 1.4
      token has 8 characters
  - name: The token is in neither the history nor the environment
    run: echo "$(docker image history --no-trunc lab/api:1 2>&1 | grep -c labtoken) $(docker run --rm --pull never lab/api:1 env 2>&1 | grep -c NPM_TOKEN)"
    expect: 0 0
  - name: The secret comes from the environment, and shared is a second context
    run: cd /home/learner/lab/cbk2/api && echo "$(grep -c labtoken compose.yaml) $(docker compose build --print 2>/dev/null | jq -c '[.target.api.secret, .target.api.contexts]')"
    expect: '0 [["id=npm_token,type=env,env=NPM_TOKEN"],{"shared":"/home/learner/lab/cbk2/shared"}]'
  - name: The cache was exported to ./cache
    run: test -f /home/learner/lab/cbk2/api/cache/index.json && echo "cache exported" || echo "no cache"
    expect: cache exported
solution: |
  cd /home/learner/lab/cbk2/api
  cat > compose.yaml <<'EOF'
  services:
    api:
      image: lab/api:1
      build:
        context: .
        secrets:
          - npm_token
        additional_contexts:
          shared: ../shared
        cache_to:
          - type=local,dest=./cache
  secrets:
    npm_token:
      environment: NPM_TOKEN
  EOF
  docker compose build
  cd ~
```

```exercise
id: dep-service-context
title: Build app on the image base builds
prompt: |
  In `~/lab/cbk2/dep`, the service **base** builds the image `depbase`, and **app** builds `depapp` from a Dockerfile that starts `FROM depbase`. On a machine without `depbase`, `docker compose build` fails: `app` looks for `depbase` on Docker Hub while `base` is still building. Make `app`'s build use the image that `base` builds, in the same build, so that the first `docker compose build` works. Keep both `image` names and both inline Dockerfiles.
file: /home/learner/lab/cbk2/dep/compose.yaml
lang: yaml
starter: |
  services:
    base:
      image: depbase
      build:
        dockerfile_inline: |
          FROM busybox:1.37
          RUN echo "tools 2.0" > /tools
    app:
      image: depapp
      build:
        dockerfile_inline: |
          FROM depbase
          CMD ["cat", "/tools"]
before: |
  docker rmi -f depbase depapp >/dev/null 2>&1
  mkdir -p /home/learner/lab/cbk2/dep
checks:
  - name: The first build works on a machine without depbase
    run: |
      cd /home/learner/lab/cbk2/dep
      docker rmi -f depbase depapp >/dev/null 2>&1
      out=$(docker compose build -q 2>&1); c=$?
      echo "exit $c"
      [ "$c" -eq 0 ] || printf '%s\n' "$out" | tail -3
    expect: exit 0
  - name: depapp has base's file
    run: docker run --rm --pull never depapp 2>&1
    expect: tools 2.0
  - name: "Building app alone builds base too, through a `service:` context"
    run: cd /home/learner/lab/cbk2/dep && docker compose build --print app 2>/dev/null | jq -c '[(.group.default.targets | sort), .target.app.contexts]'
    expect: '[["app","base"],{"depbase":"target:base"}]'
  - name: Both image names and the inline Dockerfile are kept
    run: cd /home/learner/lab/cbk2/dep && docker compose config --format json | jq -c '[.services.base.image, .services.app.image, (.services.app.build | has("dockerfile_inline"))]'
    expect: '["depbase","depapp",true]'
solution: |
  services:
    base:
      image: depbase
      build:
        dockerfile_inline: |
          FROM busybox:1.37
          RUN echo "tools 2.0" > /tools
    app:
      image: depapp
      build:
        dockerfile_inline: |
          FROM depbase
          CMD ["cat", "/tools"]
        additional_contexts:
          depbase: service:base
```

```mistakes Common mistakes
- **Setting `uid`, `gid` or `mode` on a build secret.** Compose drops them; the secret is always `root`-owned with mode `0400`. Set them on the `RUN --mount` line.
- **Using an `external` secret in `build.secrets`.** Compose skips it without a word, and a `required=true` mount fails with `secret …: not found`.
- **Passing `--ssh` twice.** Only the last one counts. Put several entries in `build.ssh`.
- **Expecting a missing cache source to fail the build.** Unsupported and missing `cache_from` entries are ignored silently; check for `importing cache manifest` in the output.
- **Building on another service's image with only `FROM`.** Nothing orders the two builds. Add `additional_contexts: { <name>: "service:<service>" }`.
- **Listing `build.platforms` without the service's `platform`.** Compose refuses the project; the service's platform must be in the list.
- **Expecting `privileged: true` to be enough.** The builder must allow `security.insecure` too, in `daemon.json` or with `--allow-insecure-entitlement`.
- **Thinking no `provenance` key means no attestation.** The builder adds a `mode=min` provenance anyway; `provenance: false` removes it.
- **Using `provenance: mode=max` with secrets in build arguments.** Every argument is written into the provenance, and pushed with the image.
- **Expecting `depends_on` to build dependencies.** `build web` builds `web` only, without `--with-dependencies`.
- **Trusting `--push` to warn about services without `image`.** They are built and kept locally, with exit status 0.
```
