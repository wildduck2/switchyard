---
id: build-secrets
title: Build secrets
summary: Builds often need a credential, to download a private package, clone a private repository or call an internal API. Passed the wrong way, that credential ends up in the image, its history or its provenance for anyone to read. This lesson recovers leaked tokens from real images, then passes secrets properly with secret mounts, SSH mounts, and the Git and HTTP authentication secrets BuildKit uses to fetch private sources.
minutes: 50
objectives:
  - Recover a token passed with `ARG`, `ENV`, a deleted `COPY` or max-mode provenance, and know which names the `SecretsUsedInArgOrEnv` check flags
  - Pass secrets with `--secret` from a file or an environment variable, and predict which one a bare `id=NAME` picks
  - Mount a secret as a file or an environment variable, with its own path, owner and mode, and make a missing one fail the build
  - Keep secrets out of logs, and rerun a step whose secret changed
  - Forward an SSH agent or key with `--ssh`, and use it in `RUN`, `ADD` and SSH Git contexts, with host keys checked
  - Authenticate Git contexts and `ADD` downloads with `GIT_AUTH_TOKEN`, `GIT_AUTH_HEADER` and the `HTTP_AUTH_*` secrets, and know which one wins
sources:
  - title: Build secrets
    url: https://docs.docker.com/build/building/secrets/
  - title: "Dockerfile reference: RUN --mount=type=secret"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypesecret
  - title: "Dockerfile reference: RUN --mount=type=ssh"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypessh
  - title: "Dockerfile reference: ADD from Git repositories"
    url: https://docs.docker.com/reference/dockerfile/#adding-private-git-repositories
  - title: SecretsUsedInArgOrEnv
    url: https://docs.docker.com/reference/build-checks/secrets-used-in-arg-or-env/
resources:
  - title: "docker buildx build: --secret"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#secret
    kind: reference
    note: "Every form of the --secret flag: file sources, environment sources and types."
  - title: "docker buildx build: --ssh"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#ssh
    kind: reference
    note: "The agent socket, key file and named forms of --ssh."
  - title: "Build cache invalidation: build secrets"
    url: https://docs.docker.com/build/cache/invalidation/#build-secrets
    kind: docs
    note: "Why changing a secret does not rebuild a step, and the build-argument trick to force it."
  - title: "Provenance attestations: min and max"
    url: https://docs.docker.com/build/metadata/attestations/slsa-provenance/
    kind: docs
    note: "What each mode records, and the warning that max mode exposes build argument values."
  - title: "Buildx: util/buildflags/secrets.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/util/buildflags/secrets.go
    kind: reference
    note: "How `--secret` is parsed: the keys it accepts, `type=env`, and the errors for anything else."
  - title: "BuildKit: session/secrets/secretsprovider/store.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/session/secrets/secretsprovider/store.go
    kind: reference
    note: "Where a secret's value is read from, the environment-then-file rule for a bare id, and the 500 KiB limit."
  - title: "BuildKit: source/git/source.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/source/git/source.go
    kind: reference
    note: "The order the Git authentication secrets are looked up in, and the `x-access-token` header a token becomes."
  - title: "BuildKit: source/http/source.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/source/http/source.go
    kind: reference
    note: "The `HTTP_AUTH_HEADER_` and `HTTP_AUTH_TOKEN_` secrets for `ADD` downloads."
  - title: "Docker Security Cheat Sheet (OWASP)"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "A checklist of container hardening rules, including keeping secrets out of images."
  - title: "GitHub Actions: secrets in builds"
    url: https://docs.docker.com/build/ci/github-actions/secrets/
    kind: docs
    note: "Passing CI secrets to docker build safely."
---

A build secret is, in the docs' words, "any piece of sensitive information, such as a password or API token, consumed as part of your application's build process" (from the docs). The docs then say what not to do: "Build arguments and environment variables are inappropriate for passing secrets to your build, because they persist in the final image." This lesson shows exactly where they persist, then works through the three things BuildKit offers instead (from the docs):

- **Secret mounts** hand a secret to one `RUN` step as a file or an environment variable.
- **SSH mounts** hand a step an SSH agent socket, so it can use a key without seeing it.
- **Git and HTTP authentication secrets** are "pre-flight" secrets: "they are not consumed within your build instruction, but they're used to provide the builder with the necessary credentials to fetch the context". They also cover `ADD` downloads.

Every run below used Docker Engine 29.8.1 with Buildx v0.37.1 and its embedded BuildKit v0.33.0, on the lab node. The token is the made-up `s3cr3t-token-123`.

## How secrets leak

### A build argument

This Dockerfile takes a token as a build argument and uses only its length:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ARG API_TOKEN
RUN echo "using a token of ${#API_TOKEN} characters" > /note.txt
$ docker build -q --build-arg API_TOKEN=s3cr3t-token-123 -t leak:arg . >/dev/null
$ docker image history --no-trunc --format "{{.CreatedBy}}" leak:arg | head -2
RUN |1 API_TOKEN=s3cr3t-token-123 /bin/sh -c echo "using a token of ${#API_TOKEN} characters" > /note.txt # buildkit
ARG API_TOKEN=s3cr3t-token-123
```

The file never held the token, yet the image does, twice:

- `ARG API_TOKEN=s3cr3t-token-123` is the history entry for the `ARG` line, with the value filled in.
- `RUN |1 API_TOKEN=s3cr3t-token-123 /bin/sh -c …` is the `RUN` step's entry. `|1` means one build argument was in scope, and its value is written in front of the command. That is how the builder records what the step ran with, so the cache can tell two values apart.

Anyone who can pull `leak:arg` can run that `history` command. The builder keeps its own copy too. `docker buildx history`, from the inspecting-and-debugging lesson of this module, records each build's arguments:

```console runnable
$ docker buildx history inspect --format json $(docker buildx history ls --format "{{.Ref}}" | head -1) 2>/dev/null | jq -c ".Config.BuildArgs // .BuildArgs" 2>/dev/null | head -1
[{"Name":"API_TOKEN","Value":"s3cr3t-token-123"}]
```

### Provenance in max mode

Pushed with its default provenance, the image's attestation holds no build arguments. With `--provenance=mode=max` it does. Here `registry:3` runs as `registry` on port 5000:

```console runnable
$ docker run -d --name registry -p 5000:5000 registry:3 >/dev/null 2>&1; docker build -q --build-arg API_TOKEN=s3cr3t-token-123 -t localhost:5000/leak:arg --push . >/dev/null; docker buildx imagetools inspect localhost:5000/leak:arg --format "{{json .Provenance.SLSA}}" | jq -c ".invocation.parameters.args // .buildDefinition.externalParameters.request.args"
null
$ docker build -q --provenance=mode=max --build-arg API_TOKEN=s3cr3t-token-123 -t localhost:5000/leak:max --push . >/dev/null; docker buildx imagetools inspect localhost:5000/leak:max --format "{{json .Provenance.SLSA}}" | jq -c ".invocation.parameters.args // .buildDefinition.externalParameters.request.args"
{"build-arg:API_TOKEN":"s3cr3t-token-123"}
```

The provenance docs say both halves (from the docs): "Values of build arguments, the identities of secrets, and rich layer metadata are not included in `mode=min`", and "Note that `mode=max` exposes the values of build arguments." The same page then says what to do: "Secret mounts don't leak outside of the build and are never included in provenance attestations." Later sections show that max mode does record a secret's **id**, but never its value.

### An environment variable

`ENV` is worse than `ARG`: the value lands in the image's configuration, and every container started from the image gets it:

```console runnable
$ cat Dockerfile.env
FROM alpine:3.22
ENV API_TOKEN=s3cr3t-token-123
RUN echo ok > /note.txt
$ docker build -q -f Dockerfile.env -t leak:env . >/dev/null; docker image inspect leak:env --format "{{json .Config.Env}}"; docker run --rm leak:env env | grep API_TOKEN
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","API_TOKEN=s3cr3t-token-123"]
API_TOKEN=s3cr3t-token-123
```

### A file copied in and deleted

Copying a token file in, using it and deleting it in the next step looks clean from inside the container:

```console runnable
$ cat Dockerfile.copy
FROM alpine:3.22
COPY token.txt /tmp/token.txt
RUN wc -c < /tmp/token.txt > /token-length && rm /tmp/token.txt
$ docker build -q -f Dockerfile.copy -t leak:copy . >/dev/null; docker run --rm leak:copy ls /tmp
```

`ls /tmp` printed nothing. But each instruction makes its own layer, and the `COPY` layer still holds the file. The `RUN` layer only adds a marker saying it was deleted. Save the image, walk its layers and read the file back:

```console runnable
$ docker save leak:copy -o copy.tar; for l in $(tar -xOf copy.tar manifest.json | jq -r ".[0].Layers[]"); do tar -xOf copy.tar $l | tar -tzf - 2>/dev/null | grep -q "tmp/token.txt" && echo "$l" && tar -xOf copy.tar $l | tar -xzOf - tmp/token.txt; echo; done | grep -v "^$"
blobs/sha256/c535d9729f91766e1eb21a71024fa35de6a00a9decbb8adfbe645a44689b6b7f
s3cr3t-token-123
```

- `manifest.json` in a `docker save` archive lists the image's layers in order, as paths under `blobs/sha256/`.
- For each layer, `tar -tzf -` lists the files it holds, and the one that holds `tmp/token.txt` gets printed and unpacked.

The same trick finds a key that one stage copies in, even when a later `RUN rm` in that stage deletes it. Multi-stage builds only help if the secret never enters a stage whose layers are shipped.

### What the build check catches

Docker's build checks, from the build checks lesson of [[writing-dockerfiles]], include `SecretsUsedInArgOrEnv`. `docker build --check` runs them without building:

```console runnable
$ docker build --check . 2>&1 | grep -A4 -E "^WARNING|SecretsUsed" | head -12
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "API_TOKEN")
Dockerfile:2
--------------------
   1 |     FROM alpine:3.22
$ docker build --check -f Dockerfile.env . 2>&1 | grep -E "SecretsUsed|^ *[0-9]+ \|" | head -6
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
   1 |     FROM alpine:3.22
   2 | >>> ENV API_TOKEN=s3cr3t-token-123
   3 |     RUN echo ok > /note.txt
   4 |     
```

The check only looks at the **name**. BuildKit's source lists the words it looks for (from the source, `frontend/dockerfile/dockerfile2llb/validations.go`):

```go
secretTokens := []string{
	"apikey",
	"auth",
	"credential",
	"credentials",
	"key",
	"password",
	"pword",
	"passwd",
	"secret",
	"token",
}
pattern := `(?i)(?:_|^)(?:` + strings.Join(secretTokens, "|") + `)(?:_|$)`
```

Then a second list lets names through that contain `public`, `file` or `version` as whole words, matched the same way. A word counts only when underscores or the ends of the name surround it, in any case. Here is a Dockerfile with ten names, checked:

```console runnable
$ cat Dockerfile.names
FROM alpine:3.22
ARG API_TOKEN
ARG APITOKEN
ARG GITHUB_TOKEN
ARG AUTH_URL
ARG DB_PASSWORD_HASH
ARG PUBLIC_KEY
ARG TOKEN_FILE
ARG PASSWORDS
ENV SECRET_VERSION=2
ENV MY_SECRET=x
$ docker build --check -f Dockerfile.names . 2>&1 | grep -E "^Do not use|^Dockerfile:|^WARNING|Check complete"
Check complete, 5 warnings have been found!
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "API_TOKEN")
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "GITHUB_TOKEN")
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "AUTH_URL")
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD_HASH")
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ENV "MY_SECRET")
```

| Name | Flagged | Why |
| --- | --- | --- |
| `API_TOKEN`, `GITHUB_TOKEN` | yes | `token` after an underscore, at the end |
| `APITOKEN` | no | no underscore around `token`, and `apitoken` is not in the list |
| `AUTH_URL` | yes | `auth` at the start. It may hold no secret at all, but the check cannot know |
| `DB_PASSWORD_HASH` | yes | `password` between underscores |
| `PUBLIC_KEY` | no | `key` matches, but `public` is allowed |
| `TOKEN_FILE` | no | `token` matches, but `file` is allowed |
| `PASSWORDS` | no | `passwords` is not `password` |
| `SECRET_VERSION` | no | `version` is allowed |
| `MY_SECRET` | yes | `secret` at the end |

So the check is a helpful net, not a guarantee. `APITOKEN` leaks exactly like `API_TOKEN` does.

```quiz
id: secret-check-names
question: "Which of these build arguments does the `SecretsUsedInArgOrEnv` check flag?"
options:
  - "`APIKEY`"
  - text: "`NPM_AUTH_TOKEN`"
    correct: true
  - "`SSH_KEY_FILE`"
  - "`PASSWORDS`"
explain: "`token` follows an underscore and ends the name. `APIKEY` has no underscore around `key` (and `apikey` must stand alone), `SSH_KEY_FILE` contains the allowed word `file`, and `PASSWORDS` is not the word `password`."
```

## Secret mounts

A secret mount has two halves. The **build command** passes the secret with `--secret`, and the **Dockerfile** asks for it in a `RUN` step with `--mount=type=secret`. The help describes the flag like this (from the help):

```text
      --secret stringArray            Secret to expose to the build
                                      (format:
                                      "id=mysecret[,src=/local/secret]")
```

Here `token.txt` holds the 16 bytes `s3cr3t-token-123`, and the step lists the secrets folder and writes the token's length:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN --mount=type=secret,id=api_token \
    ls -ln /run/secrets/ && wc -c < /run/secrets/api_token > /token-length
$ docker build --progress=plain --no-cache --secret id=api_token,src=token.txt -t sec:file . 2>&1 | sed -n "/RUN --mount/,/DONE/p"
#5 [stage-0 2/2] RUN --mount=type=secret,id=api_token     ls -ln /run/secrets/ && wc -c < /run/secrets/api_token > /token-length
#5 0.100 total 4
#5 0.100 -r--------    1 0        0               16 Sep 29 17:19 api_token
#5 DONE 0.1s
```

- `id=api_token` on both sides is what joins them. The build command offers a secret named `api_token`, and the mount asks for it by that name.
- `src=token.txt` says where the value comes from: a file on the machine running `docker build`, the client. The builder asks the client for it while the step runs.
- In the step, the secret is the file `/run/secrets/api_token`: 16 bytes, mode `-r--------` (0400), owned by uid 0 and gid 0.

After the step, nothing of it is left:

```console runnable
$ docker run --rm sec:file sh -c "cat /token-length; ls -la /run/secrets 2>&1"
16
ls: /run/secrets: No such file or directory
$ docker image history --no-trunc --format "{{.CreatedBy}}" sec:file | head -1
RUN /bin/sh -c ls -ln /run/secrets/ && wc -c < /run/secrets/api_token > /token-length # buildkit
```

The step's output, the length, is in the image. The secret file and even the `/run/secrets` folder are not. The history records the command, with the `--mount` flag dropped and no value anywhere.

```diagram build-mounts
```

```quiz
id: secret-where
question: A step uses `RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci`. Where is the `.npmrc` afterwards?
options:
  - In a layer, deleted by the next step
  - In the image history
  - text: Nowhere in the image; it existed only while that step ran
    correct: true
  - In the build context
explain: Secret mounts are temporary and never written to layers, history or cache.
```

## Where a secret comes from

`--secret` takes comma-separated `key=value` fields. Buildx's parser accepts exactly four keys (from the source, `util/buildflags/secrets.go`):

```go
switch key {
case "type":
	if value != "file" && value != "env" {
		return errors.Errorf("unsupported secret type %q", value)
	}
	typ = value
case "id":
	s.ID = value
case "source", "src":
	s.FilePath = value
case "env":
	s.Env = value
default:
	return errors.Errorf("unexpected key '%s' in '%s'", key, field)
}
…
if typ == "env" && s.Env == "" {
	s.Env = s.FilePath
	s.FilePath = ""
}
```

- `id` names the secret.
- `src` (or `source`) is a file path. `env` is an environment variable's name.
- `type=env` only matters when you wrote no `env=`. It turns `src=NAME` into `env=NAME`, so `type=env,src=API_TOKEN` reads the variable `API_TOKEN`.
- `type=file` changes nothing. The parser remembers it and never uses it.

When neither `src` nor `env` is set, the client decides once, when the build starts (from the source, `session/secrets/secretsprovider/store.go`):

```go
if f.Env == "" && f.FilePath == "" {
	if _, ok := os.LookupEnv(f.ID); ok {
		f.Env = f.ID
	} else {
		f.FilePath = f.ID
	}
}
if f.FilePath != "" {
	fi, err := os.Stat(f.FilePath)
	if err != nil {
		return nil, errors.Wrapf(err, "failed to stat %s", f.FilePath)
	}
	if fi.Size() > MaxSecretSize {
		return nil, errors.Errorf("secret %s too big. max size %#.f", f.ID, MaxSecretSize*units.B)
	}
}
```

A bare `id=API_TOKEN` reads the environment variable `API_TOKEN` if it is set, **even if empty**, and otherwise a file named `API_TOKEN` in the current folder. The docs describe only the first half: "When you use secrets from environment variables, you can omit the `env` parameter to bind the secret to a file with the same name as the variable" (from the docs).

Each rule, tried with a step that prints the secret. Printing is only for this demonstration; the Secrets in logs section below explains why real builds must not:

```console runnable
$ cat Dockerfile.id
FROM alpine:3.22
RUN --mount=type=secret,id=API_TOKEN cat /run/secrets/API_TOKEN; echo
$ API_TOKEN=from-env-value docker build --progress=plain --no-cache -f Dockerfile.id --secret id=API_TOKEN . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ " | head -2
#5 0.083 from-env-value
$ printf from-file-value > API_TOKEN; API_TOKEN=from-env-value docker build --progress=plain --no-cache -f Dockerfile.id --secret id=API_TOKEN . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ " | head -2
#5 0.085 from-env-value
$ unset API_TOKEN; docker build --progress=plain --no-cache -f Dockerfile.id --secret id=API_TOKEN . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ " | head -2
#5 0.080 from-file-value
$ rm API_TOKEN; docker build --progress=plain --no-cache -f Dockerfile.id --secret id=API_TOKEN . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -3
ERROR: failed to build: failed to stat API_TOKEN: stat API_TOKEN: no such file or directory
$ API_TOKEN=from-env-value docker build --progress=plain --no-cache -f Dockerfile.id --secret id=API_TOKEN,type=file . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -3
#5 0.103 from-env-value
```

1. The variable is set: its value is used.
2. The variable and a file called `API_TOKEN` both exist: the variable wins.
3. Only the file exists: the file is used.
4. Neither exists: the build fails before it starts, trying to read a file named after the id.
5. `type=file` with no `src`: still the variable, because the parser ignores `type=file`.

To say what you mean, name the source: `src=path` or `env=NAME`.

With an explicit `env=`, the variable is read without checking that it exists. An unset variable becomes an **empty** secret, and the build goes on:

```console runnable
$ unset NOPE; docker build --progress=plain --no-cache --secret id=api_token,env=NOPE . 2>&1 | grep -E "api_token$|ERROR" | head -2
#5 0.173 -r--------    1 0        0                0 Sep 29 17:23 api_token
```

A zero-byte file. A step that must have a real value should test for one, for example with `test -s /run/secrets/api_token`.

The other ways to get `--secret` wrong fail before the build starts:

```console runnable
$ docker build --progress=plain --no-cache -f Dockerfile.id --secret src=token.txt . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -3
ERROR: failed to build: secret missing ID
$ docker build --progress=plain --no-cache -f Dockerfile.id --secret id=API_TOKEN,src=nothere.txt . 2>&1 | grep -E "ERROR" | head -2
ERROR: failed to build: failed to stat nothere.txt: stat nothere.txt: no such file or directory
$ docker build --secret id=api_token,file=token.txt . 2>&1 | tail -1
ERROR: unexpected key 'file' in 'file=token.txt'
$ docker build --secret id=api_token,type=string,src=token.txt . 2>&1 | tail -1
ERROR: unsupported secret type "string"
$ docker build --secret api_token . 2>&1 | tail -1
ERROR: invalid field 'api_token' must be a key=value pair
```

A secret file is limited to 500 KiB, `MaxSecretSize = 500 * 1024` in BuildKit's source. 600,000 bytes fails, and exactly 512,000 is accepted:

```console runnable
$ head -c 600000 /dev/zero | tr "\0" a > big.txt; ls -l big.txt | awk "{print \$5}"
600000
$ docker build --progress=plain --no-cache --secret id=api_token,src=big.txt . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -2
ERROR: failed to build: secret api_token too big. max size 500KiB
$ head -c 512000 /dev/zero | tr "\0" a > edge.txt; docker build --progress=plain --no-cache --secret id=api_token,src=edge.txt . 2>&1 | grep -E "api_token$|ERROR" | head -2
#5 0.136 -r--------    1 0        0           512000 Sep 29 17:23 api_token
```

For something bigger, such as a whole credentials folder, a secret is the wrong tool. Pass a token that lets the step download it, or use a bind mount of a context the image never copies.

Two `--secret` flags with the same id do not add up. The later one replaces the earlier one. Here `token2.txt` holds `a-much-longer-rotated-token`, and `Dockerfile.echo`, shown in the logs section below, prints the secret:

```console runnable
$ docker build --progress=plain --no-cache -f Dockerfile.echo --secret id=api_token,src=token.txt --secret id=api_token,src=token2.txt . 2>&1 | grep '0\.[0-9]* token is'
#5 0.097 token is a-much-longer-rotated-token
```

```quiz
id: secret-bare-id
question: "`API_TOKEN` is exported in your shell and a file named `API_TOKEN` sits in the current folder. What does `docker build --secret id=API_TOKEN,type=file .` give the build?"
options:
  - The file, because of `type=file`
  - text: The environment variable's value
    correct: true
  - An error, because the source is ambiguous
  - Nothing, because no `src` was given
explain: "Buildx ignores `type=file`. With no `src` and no `env`, the client uses the environment variable when it is set and falls back to a file named after the id only when it is not."
```

## Where a secret goes in the step

The mount's options, from the Dockerfile reference:

| Option | Description (from the reference) |
| --- | --- |
| `id` | ID of the secret. Defaults to basename of the target path. |
| `target`, `dst`, `destination` | Mount the secret to the specified path. Defaults to `/run/secrets/` + `id` if unset and if `env` is also unset. |
| `env` | Mount the secret to an environment variable instead of a file, or both. (since Dockerfile v1.10.0) |
| `required` | If set to `true`, the instruction errors out when the secret is unavailable. Defaults to `false`. |
| `mode` | File mode for secret file in octal. Default `0400`. |
| `uid` | User ID for secret file. Default `0`. |
| `gid` | Group ID for secret file. Default `0`. |

One Dockerfile uses most of them:

```console runnable
$ cat Dockerfile.opts
FROM alpine:3.22
RUN adduser -D -u 1000 app
RUN --mount=type=secret,id=tok,target=/home/app/.token,uid=1000,mode=0440 \
    --mount=type=secret,id=tok,env=TOKEN \
    ls -ln /home/app/.token && echo "env has ${#TOKEN} characters" && su app -c "wc -c < /home/app/.token"
RUN --mount=type=secret,id=tok,target=relative.txt ls -ln /relative.txt 2>&1 || true
RUN --mount=type=secret,id=tok,env=TOKEN ls /run/secrets 2>&1 || true
$ docker build --progress=plain --no-cache -f Dockerfile.opts --secret id=tok,src=token.txt . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.147 -r--r-----    1 1000     0               16 Sep 29 17:19 /home/app/.token
#6 0.148 env has 16 characters
#6 0.149 16
#7 0.107 -r--------    1 0        0               16 Sep 29 17:19 /relative.txt
#8 0.109 ls: /run/secrets: No such file or directory
```

- **Step `#6`** mounts the same secret twice. The first mount puts it at `/home/app/.token`, owned by uid 1000 with mode `-r--r-----` (0440), so the `app` user can read it with `su app`. The second mount puts it in `$TOKEN`, for this step only. The reference allows `target` and `env` in one mount too, for "both".
- **Step `#7`** uses the relative target `relative.txt`. It landed at `/relative.txt` because the working folder here is `/`.
- **Step `#8`** has only `env=TOKEN`, so no file is made: `/run/secrets` does not exist.

The relative path follows `WORKDIR`, and a mount with no `id` takes its id from the target's last path part:

```console runnable
$ cat Dockerfile.tgt
FROM alpine:3.22
WORKDIR /app
RUN --mount=type=secret,target=/root/api_token ls -ln /root/api_token
RUN --mount=type=secret,id=api_token,target=rel/token.txt ls -ln /app/rel/token.txt
RUN --mount=type=secret,id=team/api_token ls -ln /run/secrets/
$ docker build --progress=plain --no-cache -f Dockerfile.tgt --secret id=api_token,src=token.txt --secret id=team/api_token,src=token.txt . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.089 -r--------    1 0        0               16 Sep 29 17:23 /root/api_token
#7 0.130 -r--------    1 0        0               16 Sep 29 17:23 /app/rel/token.txt
#8 0.084 total 4
#8 0.084 -r--------    1 0        0               16 Sep 29 17:23 api_token
```

- `target=/root/api_token` with no `id` asked for the secret `api_token`, the basename of the target.
- `target=rel/token.txt` under `WORKDIR /app` became `/app/rel/token.txt`.
- The id `team/api_token` is allowed, but the default path keeps only its last part: `/run/secrets/api_token`. BuildKit builds it as `"/run/secrets/" + path.Base(id)` (from the source, `convert_secrets.go`).

A mount with neither an id nor a target has nothing to go on:

```console runnable
$ docker build -f Dockerfile.noid . 2>&1 | grep -E "ERROR|required" | head -2
ERROR: failed to build: failed to solve: invalid secret mount. one of source, target required
```

## A missing secret

By default a mount is optional. Build the first Dockerfile of this lesson without `--secret`, and the step runs with nothing mounted:

```console runnable
$ docker build --progress=plain --no-cache . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -4
#5 0.096 ls: /run/secrets/: No such file or directory
#5 ERROR: process "/bin/sh -c ls -ln /run/secrets/ && wc -c < /run/secrets/api_token > /token-length" did not complete successfully: exit code: 1
ERROR: failed to build: failed to solve: process "/bin/sh -c ls -ln /run/secrets/ && wc -c < /run/secrets/api_token > /token-length" did not complete successfully: exit code: 1
```

This one failed only because `ls` did. A step such as `npm ci` that treats a missing `.npmrc` as "no private registry" would carry on and fail later with a confusing error, or quietly produce a different image. `required=true` makes the builder check first:

```console runnable
$ cat Dockerfile.req
FROM alpine:3.22
RUN --mount=type=secret,id=api_token,required=true wc -c < /run/secrets/api_token
$ docker build --progress=plain --no-cache -f Dockerfile.req . 2>&1 | grep -E "ERROR|secret" | head -4
#5 [stage-0 2/2] RUN --mount=type=secret,id=api_token,required=true wc -c < /run/secrets/api_token
#5 ERROR: secret api_token: not found
 > [stage-0 2/2] RUN --mount=type=secret,id=api_token,required=true wc -c < /run/secrets/api_token:
   2 | >>> RUN --mount=type=secret,id=api_token,required=true wc -c < /run/secrets/api_token
```

`secret api_token: not found` names the missing id, before the command runs.

To learn which secrets a Dockerfile wants before you build it, ask for its outline, from the inspecting-and-debugging lesson of this module:

```console runnable
$ cat Dockerfile.outline
FROM alpine:3.22
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc,required=true \
    --mount=type=secret,id=sentry_token,env=SENTRY_AUTH_TOKEN \
    --mount=type=ssh \
    echo building
$ docker buildx build --call outline -f Dockerfile.outline . 2>&1
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile.outline
#1 transferring dockerfile: 238B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.4s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s
SECRET         REQUIRED
npmrc          true
sentry_token   

SSH       REQUIRED
default   
```

With `format=json`, each entry also says which lines ask for it:

```console runnable
$ docker buildx build --call outline,format=json -f Dockerfile.outline . 2>/dev/null | jq -c ".secrets, .ssh"
[{"name":"npmrc","required":true,"location":{"ranges":[{"start":{"line":2},"end":{"line":2}},{"start":{"line":3},"end":{"line":3}},{"start":{"line":4},"end":{"line":4}},{"start":{"line":5},"end":{"line":5}}]}},{"name":"sentry_token","location":{"ranges":[{"start":{"line":2},"end":{"line":2}},{"start":{"line":3},"end":{"line":3}},{"start":{"line":4},"end":{"line":4}},{"start":{"line":5},"end":{"line":5}}]}}]
[{"name":"default","location":{"ranges":[{"start":{"line":2},"end":{"line":2}},{"start":{"line":3},"end":{"line":3}},{"start":{"line":4},"end":{"line":4}},{"start":{"line":5},"end":{"line":5}}]}}]
```

Lines 2 to 5 are the one `RUN` instruction, continued over four lines. Optional entries have no `required` field.

## Secrets and the cache

A secret's value is not part of the step's cache key. Build, rotate the token and build again:

```console runnable
$ cat Dockerfile.cache
FROM alpine:3.22
RUN --mount=type=secret,id=api_token wc -c < /run/secrets/api_token > /token-length
$ docker build --progress=plain -f Dockerfile.cache --secret id=api_token,src=token.txt -t sec:cache2 . 2>&1 | grep -E '^#[0-9]+ \[stage|CACHED'
#4 [stage-0 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [stage-0 2/2] RUN --mount=type=secret,id=api_token wc -c < /run/secrets/api_token > /token-length
#5 CACHED
$ docker build --progress=plain -f Dockerfile.cache --secret id=api_token,src=token2.txt -t sec:cache2 . 2>&1 | grep -E '^#[0-9]+ \[stage|CACHED'; docker run --rm sec:cache2 cat /token-length
#4 [stage-0 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [stage-0 2/2] RUN --mount=type=secret,id=api_token wc -c < /run/secrets/api_token > /token-length
#5 CACHED
16
```

The step was cached from an earlier run, and the new 27-byte token did not change that. The image still says 16. That is deliberate, since an expiring token should not rebuild everything. It also means a step that bakes a secret-derived result into the image, such as a downloaded file, keeps the old result. To rerun that step:

- **`--no-cache-filter <stage>`** reruns the named stage's steps. The stage needs a name, so here it is `AS build`:

  ```console runnable
  $ cat Dockerfile.named
  FROM alpine:3.22 AS build
  RUN --mount=type=secret,id=api_token wc -c < /run/secrets/api_token > /token-length
  $ docker build -q -f Dockerfile.named --secret id=api_token,src=token.txt -t sec:named . >/dev/null; docker build --progress=plain --no-cache-filter build -f Dockerfile.named --secret id=api_token,src=token2.txt -t sec:named . 2>&1 | grep -E '^#[0-9]+ \[build|CACHED|DONE'; docker run --rm sec:named cat /token-length
  #1 DONE 0.0s
  #2 DONE 0.4s
  #3 DONE 0.0s
  #4 [build 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
  #4 CACHED
  #5 [build 2/2] RUN --mount=type=secret,id=api_token wc -c < /run/secrets/api_token > /token-length
  #5 DONE 0.1s
  #6 DONE 0.1s
  27
  ```

- **A build argument the step uses** changes its cache key. The cache invalidation docs suggest this, with a value that changes each time:

  ```console runnable
  $ cat Dockerfile.bust
  FROM alpine:3.22
  ARG CACHEBUST
  RUN --mount=type=secret,id=api_token wc -c < /run/secrets/api_token > /token-length
  $ docker build -q -f Dockerfile.bust --secret id=api_token,src=token.txt --build-arg CACHEBUST=1 -t sec:bust . >/dev/null; docker build --progress=plain -f Dockerfile.bust --secret id=api_token,src=token2.txt --build-arg CACHEBUST=$(date +%s) -t sec:bust . 2>&1 | grep -E "^#[0-9]+ (CACHED|DONE|\[2/2\])"; docker run --rm sec:bust cat /token-length
  #1 DONE 0.0s
  #2 DONE 0.4s
  #3 DONE 0.0s
  #4 CACHED
  #5 DONE 0.1s
  #6 DONE 0.1s
  27
  ```

  `#4`, the `FROM`, was cached. `#5`, the `RUN`, ran again because `CACHEBUST` changed, and the image now says 27. Every step after `ARG CACHEBUST` that uses it reruns, so put the `ARG` just before the step it should bust.

```quiz
id: secret-cache
question: You rotate a token and rebuild. The step that uses it as a secret mount shows `CACHED`. Why?
options:
  - The secret was not passed
  - text: Secret values are not part of the cache key, so the step is reused
    correct: true
  - Secrets are stored in the cache
  - The builder is broken
explain: Force a rerun with `--no-cache-filter` on the step's stage, or by changing a build argument the step uses, such as a CACHEBUST argument.
```

## Secrets in logs and records

A secret mount keeps the value out of the image. It does not stop the step from printing it:

```console runnable
$ cat Dockerfile.echo
FROM alpine:3.22
RUN --mount=type=secret,id=api_token echo "token is $(cat /run/secrets/api_token)"
$ docker build --progress=plain --no-cache -f Dockerfile.echo --secret id=api_token,src=token.txt . 2>&1 | grep "token is"
#5 [stage-0 2/2] RUN --mount=type=secret,id=api_token echo "token is $(cat /run/secrets/api_token)"
#5 0.119 token is s3cr3t-token-123
$ docker buildx history logs $(docker buildx history ls --format "{{.Ref}}" | head -1) 2>&1 | grep "token is"
#5 [stage-0 2/2] RUN --mount=type=secret,id=api_token echo "token is $(cat /run/secrets/api_token)"
#5 0.119 token is s3cr3t-token-123
```

The token is in the terminal, and the builder kept the log, so `docker buildx history logs` prints it again later. CI systems keep build logs too, and GitHub Actions hides only values it knows are secrets. Tools that print their configuration or run in a verbose mode (`set -x`, `curl -v`, `npm --loglevel verbose`) can print a secret without an `echo`.

What the builder's records do hold:

- **The build history** keeps build arguments, as the first section showed. It keeps no secrets:

  ```console runnable
  $ docker buildx history inspect --format json $(docker buildx history ls --format "{{.Ref}}" | head -1) | jq -c ".Config"
  {"ImageResolveMode":"local"}
  ```

  That record is for the `sec:named` build above, which passed a secret and no build arguments.

- **Max-mode provenance** records which secrets the build asked for, never their values. `Dockerfile.prov` has the `npmrc` and `sentry_token` mounts of the outline example without the SSH one:

  ```console runnable
  $ docker build -q --provenance=mode=max -f Dockerfile.prov --secret id=npmrc,src=token.txt --secret id=sentry_token,src=token.txt -t localhost:5000/sec:prov --push . >/dev/null; docker buildx imagetools inspect localhost:5000/sec:prov --format "{{json .Provenance.SLSA}}" | jq -c ".buildDefinition.internalParameters.secrets // .invocation.parameters.secrets"
  null
  $ docker buildx imagetools inspect localhost:5000/sec:prov --format "{{json .Provenance.SLSA}}" | jq -c ".buildDefinition.externalParameters.request.secrets"
  [{"id":"npmrc"},{"id":"sentry_token","optional":true}]
  $ docker buildx imagetools inspect localhost:5000/sec:prov --format "{{json .Provenance.SLSA}}" | grep -c s3cr3t
  0
  ```

  The first command looked in the wrong place, and `null` says so. The secrets are listed under `externalParameters.request.secrets`, with `optional: true` for the one without `required=true`. `grep -c s3cr3t` counts zero matches for the value in the whole attestation.

## SSH mounts

An SSH key is a secret too, but tools such as `ssh` and `git` want an SSH **agent**: a process that holds keys and signs login challenges for other programs, without giving the keys out. `RUN --mount=type=ssh` gives a step a socket that talks to an agent on the client. The Dockerfile reference puts it this way: "This mount type allows the build container to access SSH keys via SSH agents, with support for passphrases" (from the reference).

The help describes `--ssh` like this (from the help):

```text
      --ssh stringArray               SSH agent socket or keys to expose
                                      to the build (format:
                                      "default|<id>[=<socket>|<key>[,<key>]]")
```

### A Git server to log in to

The runs below need a private repository behind SSH. This small image runs `sshd` with a `git` user that may only run Git commands, and one bare repository at `/srv/app.git` holding a `README` and a `Dockerfile`. It trusts one public key, `id_lab.pub`:

```console runnable
$ ssh-keygen -q -t ed25519 -N "" -C lab -f id_lab && ssh-keygen -q -t ed25519 -N hunter22 -C lab-pass -f id_pass && ls
id_lab
id_lab.pub
id_pass
id_pass.pub
server
$ cat server/Dockerfile
FROM alpine:3.22
RUN apk add --no-cache openssh-server git \
 && ssh-keygen -A \
 && adduser -D -s /usr/bin/git-shell git \
 && sed -i 's/^git:!/git:*/' /etc/shadow
COPY authorized_keys /home/git/.ssh/authorized_keys
RUN chown -R git:git /home/git/.ssh && chmod 700 /home/git/.ssh && chmod 600 /home/git/.ssh/authorized_keys \
 && git init -q --bare -b main /srv/app.git \
 && git clone -q /srv/app.git /tmp/w && cd /tmp/w \
 && echo "private code" > README \
 && printf 'FROM alpine:3.22\nCOPY README /\nCMD ["cat", "/README"]\n' > Dockerfile \
 && git add README Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm init \
 && git push -q origin main && rm -rf /tmp/w && chown -R git:git /srv/app.git
CMD ["/usr/sbin/sshd", "-D", "-e"]
$ docker build -q -t lab/gitssh server >/dev/null && docker run -d --name gitssh -p 2222:22 lab/gitssh >/dev/null && docker ps --filter name=gitssh --format "{{.Names}} {{.Ports}}"
gitssh 0.0.0.0:2222->22/tcp, [::]:2222->22/tcp
```

- `id_lab` has no passphrase (`-N ""`). `id_pass` has the passphrase `hunter22`. `server/authorized_keys` is a copy of `id_lab.pub`.
- `ssh-keygen -A` makes the server's host keys, which prove to clients that they reached this server.
- `adduser -s /usr/bin/git-shell git` gives the `git` user a shell that only runs Git's own commands.
- `sed 's/^git:!/git:*/' /etc/shadow`: Alpine's `adduser -D` locks the account with `!`, and `sshd` refuses locked accounts even for key logins. `*` means "no password" without locking it.
- `sshd -D -e` stays in the foreground and logs to standard error, so `docker logs gitssh` shows each login.

The lab node's address is `172.19.0.3`, from `hostname -i`. Steps in `RUN` reach the server there, on port 2222.

Start an agent, add the key and try it:

```console runnable
$ eval "$(ssh-agent -s)" >/dev/null; echo "$SSH_AUTH_SOCK"
/home/learner/.ssh/agent/s.7YV0wBDIpd.agent.bEQoEfYUSX
$ ssh-add id_lab; ssh-add -l
Identity added: id_lab (lab)
256 SHA256:KPkceuySWtZSAIMFgDqsYw2WiShC3n1yu+8iy2zmwMg lab (ED25519)
$ ssh -p 2222 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=known_hosts git@127.0.0.1 2>&1
Pseudo-terminal will not be allocated because stdin is not a terminal.
Warning: Permanently added '[127.0.0.1]:2222' (ED25519) to the list of known hosts.
fatal: Interactive git shell is not enabled.
hint: ~/git-shell-commands should exist and have read and execute access.
$ GIT_SSH_COMMAND='ssh -o UserKnownHostsFile=known_hosts' git ls-remote ssh://git@127.0.0.1:2222/srv/app.git
4fc52267ebcc3d8d6d943f8e30c5311a96af2ab7	HEAD
4fc52267ebcc3d8d6d943f8e30c5311a96af2ab7	refs/heads/main
```

- `ssh-agent -s` prints shell commands that set `SSH_AUTH_SOCK`, the agent's socket, and `eval` runs them. Every program that wants the agent reads that variable.
- `ssh-add -l` lists the agent's keys by fingerprint: the ED25519 key with the comment `lab`.
- The `ssh` login worked. `git-shell` then refused an interactive session, which proves the key was accepted.
- `git ls-remote` lists the repository's branches over SSH: `main` at commit `4fc5226…`.

### RUN --mount=type=ssh

```console runnable
$ cat Dockerfile.agent
FROM alpine:3.22
RUN apk add --no-cache openssh-client git >/dev/null
RUN --mount=type=ssh ls -ln /run/buildkit/ && echo "SSH_AUTH_SOCK=$SSH_AUTH_SOCK" && ssh-add -l
$ docker build --progress=plain --no-cache -f Dockerfile.agent --ssh default . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.154 total 0
#6 0.154 srw-------    1 0        0                0 Sep 29 17:39 ssh_agent.0
#6 0.154 SSH_AUTH_SOCK=/run/buildkit/ssh_agent.0
#6 0.162 256 SHA256:KPkceuySWtZSAIMFgDqsYw2WiShC3n1yu+8iy2zmwMg lab (ED25519)
```

- `--ssh default` forwards the agent at `$SSH_AUTH_SOCK` under the id `default`, and a mount with no `id` asks for `default`.
- In the step, the agent is the socket `/run/buildkit/ssh_agent.0` (`s` in `srw-------` means socket), mode 0600, owned by root. BuildKit sets `SSH_AUTH_SOCK` to it.
- `ssh-add -l` inside the build lists the same fingerprint as on the client. The key itself stayed in the client's agent. Only signing requests crossed into the build.

The mount options, from the Dockerfile reference:

| Option | Description (from the reference) |
| --- | --- |
| `id` | ID of SSH agent socket or key. Defaults to "default". |
| `target`, `dst`, `destination` | SSH agent socket path. Defaults to `/run/buildkit/ssh_agent.${N}`. |
| `required` | If set to `true`, the instruction errors out when the key is unavailable. Defaults to `false`. |
| `mode` | File mode for socket in octal. Default `0600`. |
| `uid` | User ID for socket. Default `0`. |
| `gid` | Group ID for socket. Default `0`. |

Without `--ssh`, an optional mount is skipped, like a missing secret. `required=true` stops the build instead:

```console runnable
$ docker build --progress=plain --no-cache -f Dockerfile.agent . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR' | head -4
#6 0.132 ls: /run/buildkit/: No such file or directory
#6 ERROR: process "/bin/sh -c ls -ln /run/buildkit/ && echo \"SSH_AUTH_SOCK=$SSH_AUTH_SOCK\" && ssh-add -l" did not complete successfully: exit code: 1
ERROR: failed to build: failed to solve: process "/bin/sh -c ls -ln /run/buildkit/ && echo \"SSH_AUTH_SOCK=$SSH_AUTH_SOCK\" && ssh-add -l" did not complete successfully: exit code: 1
$ cat Dockerfile.req
FROM alpine:3.22
RUN --mount=type=ssh,required=true true
$ docker build --progress=plain -f Dockerfile.req . 2>&1 | grep ERROR | head -2
#5 ERROR: unset ssh forward key default
ERROR: failed to build: failed to solve: unset ssh forward key default
```

Like a secret, the SSH mount is not part of the cache key. The build without `--ssh` above needed `--no-cache`. Without it, the step is simply reused from the run that had the agent:

```console runnable
$ docker build --progress=plain -f Dockerfile.agent . 2>&1 | grep -E "^#[0-9]+ \[|CACHED" | tail -3
#5 CACHED
#6 [stage-0 3/3] RUN --mount=type=ssh ls -ln /run/buildkit/ && echo "SSH_AUTH_SOCK=$SSH_AUTH_SOCK" && ssh-add -l
#6 CACHED
```

### What --ssh can forward

`Dockerfile.list` runs only `ssh-add -l` in its SSH step:

```console runnable
$ docker build --progress=plain --no-cache -f Dockerfile.list --ssh default=$SSH_AUTH_SOCK . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.158 256 SHA256:KPkceuySWtZSAIMFgDqsYw2WiShC3n1yu+8iy2zmwMg lab (ED25519)
$ docker build --progress=plain --no-cache -f Dockerfile.list --ssh default=id_lab . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.119 256 SHA256:KPkceuySWtZSAIMFgDqsYw2WiShC3n1yu+8iy2zmwMg  (ED25519)
$ docker build --progress=plain --no-cache -f Dockerfile.list --ssh default=id_pass . 2>&1 | grep ERROR | head -1
ERROR: failed to build: failed to convert agent config {default [id_pass] false}: failed to convert agent config for ID: "default": failed to parse id_pass: ssh: this private key is passphrase protected
$ docker build --progress=plain --no-cache -f Dockerfile.list --ssh default=/dev/null . 2>&1 | grep ERROR | head -1
ERROR: failed to build: failed to convert agent config {default [/dev/null] false}: failed to convert agent config for ID: "default": failed to parse /dev/null: ssh: no key found
$ docker build --progress=plain --no-cache -f Dockerfile.list --ssh default=id_lab.pub . 2>&1 | grep ERROR | head -1
ERROR: failed to build: failed to convert agent config {default [id_lab.pub] false}: failed to convert agent config for ID: "default": failed to parse id_lab.pub: ssh: no key found
$ docker build --progress=plain --no-cache -f Dockerfile.list --ssh default=id_lab,id_pass.pub . 2>&1 | grep -E 'ERROR|^#[0-9]+ [0-9.]+ ' | head -3
ERROR: failed to build: failed to convert agent config {default [id_lab id_pass.pub] false}: failed to convert agent config for ID: "default": failed to parse id_pass.pub: ssh: no key found
```

1. `default=$SSH_AUTH_SOCK` names the agent's socket explicitly. It is the same as a bare `default`.
2. `default=id_lab` is a **private key file**. Buildx reads it and runs a small agent of its own for the build, so no `ssh-agent` is needed. That agent does not keep the key's comment, so `lab` is missing from the listing.
3. A key with a passphrase is refused. The reference says so: "pem files with passphrases are not supported" (from the reference). Load such a key into `ssh-agent`, which asks for the passphrase once, and forward the agent.
4. `/dev/null`, and a **public** key such as `id_lab.pub`, hold no private key: `ssh: no key found`.
5. Several key files for one id are separated by commas, and each one must parse.

### Several ids and a custom socket path

An id lets one build use different keys in different steps. Step `#6` below asks for two ids, and step `#7` puts the socket where a non-root user can use it:

```console runnable
$ cat Dockerfile.ids
FROM alpine:3.22
RUN apk add --no-cache openssh-client >/dev/null && adduser -D -u 1000 app
RUN --mount=type=ssh,id=deploy \
    --mount=type=ssh,id=default \
    ls -ln /run/buildkit/ && echo "SSH_AUTH_SOCK=$SSH_AUTH_SOCK"
RUN --mount=type=ssh,id=deploy,target=/home/app/agent.sock,uid=1000 \
    ls -ln /home/app/agent.sock && echo "SSH_AUTH_SOCK=$SSH_AUTH_SOCK" && su app -c "SSH_AUTH_SOCK=/home/app/agent.sock ssh-add -l"
$ docker build --progress=plain --no-cache -f Dockerfile.ids --ssh deploy=id_lab --ssh default . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.120 total 0
#6 0.120 srw-------    1 0        0                0 Sep 29 17:26 ssh_agent.0
#6 0.120 srw-------    1 0        0                0 Sep 29 17:26 ssh_agent.1
#6 0.120 SSH_AUTH_SOCK=/run/buildkit/ssh_agent.0
#7 0.130 srw-------    1 1000     0                0 Sep 29 17:26 /home/app/agent.sock
#7 0.131 SSH_AUTH_SOCK=/home/app/agent.sock
#7 0.135 256 SHA256:KPkceuySWtZSAIMFgDqsYw2WiShC3n1yu+8iy2zmwMg  (ED25519)
```

- Two mounts get two sockets, numbered in the order the mounts are written: `ssh_agent.0` for `deploy`, `ssh_agent.1` for `default`. `SSH_AUTH_SOCK` points at the **first** one. To use the other, a command sets `SSH_AUTH_SOCK` itself.
- With `target`, the socket sits at that path, and `SSH_AUTH_SOCK` follows it. `uid=1000` let the `app` user use it.

Now build it with only `--ssh default`:

```console runnable
$ docker build --progress=plain --no-cache -f Dockerfile.ids --ssh default . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR" | head -4
#6 0.130 total 0
#6 0.130 srw-------    1 0        0                0 Sep 29 17:27 ssh_agent.1
#6 0.130 SSH_AUTH_SOCK=/run/buildkit/ssh_agent.0
#7 0.105 ls: /home/app/agent.sock: No such file or directory
```

The optional `deploy` mount was skipped, so `ssh_agent.0` does not exist, yet `SSH_AUTH_SOCK` still points at it. A command in that step that relies on `SSH_AUTH_SOCK` finds no agent, even though `default` was forwarded. Mark mounts a step cannot do without as `required=true`, so the build names the missing id instead.

```quiz
id: ssh-first-socket
question: "A step has `--mount=type=ssh,id=deploy --mount=type=ssh`, and you build with only `--ssh default`. What does `SSH_AUTH_SOCK` point to in that step?"
options:
  - The `default` agent's socket
  - text: "`/run/buildkit/ssh_agent.0`, which does not exist"
    correct: true
  - Nothing; it is unset
  - The build fails before the step
explain: "The variable names the first mount's socket. The optional `deploy` mount was skipped, so its socket was never made, while `default` sits at `ssh_agent.1`."
```

### Host keys

An agent proves who **you** are. The server's host key proves who **it** is, and `ssh` refuses a server it has no record of. A clone in a `RUN` step shows that:

```console runnable
$ cat Dockerfile.clone
FROM alpine:3.22
RUN apk add --no-cache openssh-client git >/dev/null
ARG GIT_HOST
RUN --mount=type=ssh git clone -q ssh://git@${GIT_HOST}:2222/srv/app.git /src && cat /src/README
$ docker build --progress=plain --no-cache -f Dockerfile.clone --build-arg GIT_HOST=$(hostname -i) --ssh default . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#6 0.159 Host key verification failed.
#6 0.159 fatal: Could not read from remote repository.
#6 0.159 
#6 0.159 Please make sure you have the correct access rights
#6 0.159 and the repository exists.
#6 ERROR: process "/bin/sh -c git clone -q ssh://git@${GIT_HOST}:2222/srv/app.git /src && cat /src/README" did not complete successfully: exit code: 128
ERROR: failed to build: failed to solve: process "/bin/sh -c git clone -q ssh://git@${GIT_HOST}:2222/srv/app.git /src && cat /src/README" did not complete successfully: exit code: 128
```

The agent was there. `Host key verification failed` means the build's `~/.ssh/known_hosts` had no entry for the server, and a command with no terminal cannot ask "are you sure?".

The reference's GitLab example fixes it with `ssh-keyscan gitlab.com >> ~/.ssh/known_hosts` in a `RUN` step. That accepts whatever key answers at build time, and the cache keeps that answer. It is safer to fetch the key once, check its fingerprint against the one your Git host publishes, and keep the file with the Dockerfile:

```console runnable
$ ssh-keyscan -p 2222 -t ed25519 $(hostname -i) 2>/dev/null > known_hosts; cut -c1-60 known_hosts
# 172.19.0.3:2222 SSH-2.0-OpenSSH_10.0
[172.19.0.3]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILW1Ki
$ cat Dockerfile.clone2
FROM alpine:3.22
RUN apk add --no-cache openssh-client git >/dev/null
ARG GIT_HOST
COPY known_hosts /home/learner/.ssh/known_hosts
RUN --mount=type=ssh git clone -q ssh://git@${GIT_HOST}:2222/srv/app.git /src && cat /src/README
$ docker build --progress=plain --no-cache -f Dockerfile.clone2 --build-arg GIT_HOST=$(hostname -i) --ssh default . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ |ERROR"
#8 0.243 private code
```

- `-p 2222` scans that port, and `-t ed25519` asks for that key type only.
- The first output line is a comment with the server's version. The second is the entry: `[host]:port`, the key type and the base64 public key, cut to 60 characters here. A port other than 22 is written in brackets.
- A `known_hosts` file holds public keys, so copying it into the image leaks nothing.

### ADD over SSH

`ADD` clones a Git repository by itself, without `git` in the image (from the reference): "To add a repository via SSH, whether public or private, you must pass an SSH key for authentication." The address is either the short form `git@host:path.git`, which has no room for a port, or a full `ssh://` URL like this one:

```console runnable
$ cat Dockerfile.add
FROM alpine:3.22
ARG GIT_HOST
ADD ssh://git@${GIT_HOST}:2222/srv/app.git /src
RUN ls -l /src && cat /src/README
$ docker build --progress=plain -f Dockerfile.add --build-arg GIT_HOST=$(hostname -i) . 2>&1 | grep -E 'ERROR|#[0-9]+ \[' | head -6
#1 [internal] load build definition from Dockerfile.add
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [2/3] ADD ssh://git@172.19.0.3:2222/srv/app.git /src
#4 ERROR: unset ssh forward key default
#5 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
$ docker build --progress=plain -f Dockerfile.add --build-arg GIT_HOST=$(hostname -i) --ssh default . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR|\[1/3\]|\[2/3\]|ssh://'
#4 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [2/3] ADD ssh://git@172.19.0.3:2222/srv/app.git /src
#5 0.125 ref: refs/heads/main	HEAD
#5 0.126 4fc52267ebcc3d8d6d943f8e30c5311a96af2ab7	HEAD
#5 0.247 4fc52267ebcc3d8d6d943f8e30c5311a96af2ab7	refs/heads/main
#5 0.012 Initialized empty Git repository in /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/299/fs/
#5 0.131 ref: refs/heads/main	HEAD
#5 0.132 4fc52267ebcc3d8d6d943f8e30c5311a96af2ab7	HEAD
#5 0.259 From ssh://172.19.0.3:2222/srv/app
#5 0.259  * [new branch]      main       -> main
#5 0.259  * [new branch]      main       -> origin/main
#5 0.261 4fc52267ebcc3d8d6d943f8e30c5311a96af2ab7
#6 [2/3] ADD ssh://git@172.19.0.3:2222/srv/app.git /src
#7 0.091 total 8
#7 0.091 -rw-r--r--    1 root     root            54 Sep 29 17:27 Dockerfile
#7 0.091 -rw-r--r--    1 root     root            13 Sep 29 17:27 README
#7 0.092 private code
```

- Without `--ssh`, `ADD` fails with the same `unset ssh forward key default` as a required mount. An SSH `ADD` always uses the id `default`.
- With it, step `#5` is the builder's own Git client at work. It asks the server where `HEAD` points (`ref: refs/heads/main`), fetches that commit into a fresh repository in the builder's storage, and checks it out. Step `#6` puts the files into the image at `/src`.
- The reference's `ADD --keep-git-dir=true` "lets you preserve the `.git` directory" (from the reference), so without it the checkout has none.

So who checked the host key? Nobody wrote a `known_hosts` for this build. The server's log for one run shows what happened:

```console runnable
$ docker logs --since 1790702940 gitssh 2>&1 | cut -c1-80
Connection closed by 172.19.0.3 port 49844 [preauth]
Accepted publickey for git from 172.19.0.3 port 49848 ssh2: ED25519 SHA256:KPkce
Received disconnect from 172.19.0.3 port 49848:11: disconnected by user
Disconnected from user git 172.19.0.3 port 49848
Accepted publickey for git from 172.19.0.3 port 49856 ssh2: ED25519 SHA256:KPkce
Received disconnect from 172.19.0.3 port 49856:11: disconnected by user
Disconnected from user git 172.19.0.3 port 49856
```

The first connection closed before any login, marked `[preauth]`. That was a key scan. When the Dockerfile frontend turns `ADD ssh://…` into build steps, it scans the server's host key and passes it along as the known host (from the source, `client/llb/source.go`):

```go
if gi.KnownSSHHosts != "" {
	attrs[pb.AttrKnownSSHHosts] = gi.KnownSSHHosts
} else {
	keyscan, err := sshutil.SSHKeyScan(remote.Host)
	if err == nil {
		// best effort
		attrs[pb.AttrKnownSSHHosts] = keyscan
	}
}
```

If the scan fails, the Git client turns checking off (from the source, `util/gitutil/git_cli.go`):

```go
gitSSHCommand := "ssh -F " + os.DevNull
if knownHosts != "" {
	gitSSHCommand += " -o UserKnownHostsFile=" + knownHosts
} else {
	gitSSHCommand += " -o StrictHostKeyChecking=no"
}
```

Either way, `ADD` over SSH trusts whichever server answers at that address. The two logins after the scan are the `HEAD` lookup and the fetch. The Dockerfile has no option to pin a host key for `ADD`. When the server's identity matters, clone in a `RUN` step with your own `known_hosts`, or pin the commit with `ADD --checksum=<commit>` so another server cannot hand you different code.

```quiz
id: add-ssh-hostkey
question: "`ADD git@git.example.com:acme-corp/app.git /src` builds fine with `--ssh default` and no `known_hosts` anywhere. Why?"
options:
  - "`ADD` does not use SSH host keys"
  - text: The frontend scans the server's host key at build time and trusts it, or turns checking off if the scan fails
    correct: true
  - The client's `~/.ssh/known_hosts` is forwarded with the agent
  - "`--ssh default` includes the host keys of every server the agent knows"
explain: "The scan is best effort and trusts whatever answers. To check the server, clone in `RUN` with a `known_hosts` you verified, or pin the commit with `--checksum`."
```

### A Git context over SSH

A private repository can be the whole build context. The repository above has its own Dockerfile:

```console runnable
$ docker build --progress=plain --no-cache -t sec:ctx ssh://git@$(hostname -i):2222/srv/app.git 2>&1 | grep -E '^#[0-9]+ \[|ERROR|DONE' | head -8
#1 [internal] load git source ssh://git@172.19.0.3:2222/srv/app.git
#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.4s
#3 [1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#4 [2/2] COPY README /
#4 DONE 0.0s
#5 DONE 0.1s
$ docker build -q --ssh default -t sec:ctx ssh://git@$(hostname -i):2222/srv/app.git >/dev/null && docker run --rm sec:ctx
private code
```

The first build has no `--ssh`, and it still worked. Buildx adds it for you when the context is an SSH Git address (from the source, `commands/build.go`):

```go
sshSpecs := in.SSH
if len(sshSpecs) == 0 && buildflags.IsGitSSH(in.ContextPath) {
	sshSpecs = append(sshSpecs, &buildflags.SSH{ID: "default"})
}
```

That forwards the agent in `SSH_AUTH_SOCK`, so with no agent it fails:

```console runnable
$ SSH_AUTH_SOCK= docker build -q -t sec:ctx ssh://git@$(hostname -i):2222/srv/app.git 2>&1 | tail -1
ERROR: failed to build: failed to convert agent config {default [] false}: invalid empty ssh agent socket: make sure SSH_AUTH_SOCK is set
```

```command
id: ssh-key-cmd
question: Build the current folder, forwarding the private key file `deploy_key` under the SSH id `deploy`.
accept:
  - docker build --ssh deploy=deploy_key .
  - docker buildx build --ssh deploy=deploy_key .
  - docker build --ssh=deploy=deploy_key .
pattern: '^docker (buildx )?build --ssh[ =]deploy=deploy_key \.$'
```

## Secrets and SSH in Bake

A Bake target takes a `secret` list in the same syntax as `--secret`, and an `ssh` list in the syntax of `--ssh`. The docs' example reads a file from the home folder (from the docs):

```hcl
variable "HOME" {
  default = null
}

target "default" {
  secret = [
    "id=aws,src=${HOME}/.aws/credentials"
  ]
}
```

`docker buildx bake --print` shows how Bake parsed the entries. This one sits in the SSH lab folder, next to `Dockerfile.list` and `id_lab`, with the agent running:

```console runnable
$ cat docker-bake.hcl
target "default" {
  dockerfile = "Dockerfile.list"
  secret = [
    "id=api_token,src=../mount/token.txt",
    "type=env,id=GIT_AUTH_TOKEN,env=GITHUB_TOKEN",
  ]
  ssh = ["default", "deploy=id_lab"]
}
$ GITHUB_TOKEN=labtoken docker buildx bake --print 2>/dev/null | jq ".target.default | {secret, ssh}"
{
  "secret": [
    {
      "id": "api_token",
      "src": "../mount/token.txt"
    },
    {
      "id": "GIT_AUTH_TOKEN",
      "env": "GITHUB_TOKEN"
    }
  ],
  "ssh": [
    {
      "id": "default"
    },
    {
      "id": "deploy",
      "paths": [
        "id_lab"
      ]
    }
  ]
}
```

The printed definition holds the sources, `src` and `env`, never the values, so it is safe to share. `--print` still checks the SSH entries, so with no agent it fails like the Git context above:

```console runnable
$ SSH_AUTH_SOCK= docker buildx bake --print 2>&1 | tail -1
ERROR: failed to convert agent config {default [] false}: invalid empty ssh agent socket: make sure SSH_AUTH_SOCK is set
```

## Git over HTTP: GIT_AUTH_TOKEN and GIT_AUTH_HEADER

Over HTTPS, a private repository wants a username and password or a token. The docs name the two secrets BuildKit looks for (from the docs):

- "**`GIT_AUTH_TOKEN`**: Uses Basic authentication with a fixed username of `x-access-token` (the GitHub-style default)"
- "**`GIT_AUTH_HEADER`**: Uses the raw authorization header value you provide (works with any Git provider)"

They are used for a Git URL as the build context, and for `ADD` of a Git URL.

### A Git server that wants a token

This nginx server serves a bare repository over plain HTTP. It answers `401 Unauthorized` unless the `Authorization` header is one of two values, and logs each request's method, path, status and header:

```console runnable
$ cat nginx.conf
map $http_authorization $authok {
    default 0;
    "~*^basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw==$" 1;
    "Bearer labtoken" 1;
}
log_format auth '$request_method $uri $status "$http_authorization"';
server {
    listen 80;
    access_log /dev/stdout auth;
    root /usr/share/nginx/html;
    location / {
        if ($authok = 0) {
            add_header WWW-Authenticate 'Basic realm="lab"' always;
            return 401;
        }
    }
}
$ ls srv/private srv/private/app.git
srv/private:
app.git
tool.txt

srv/private/app.git:
HEAD
config
description
hooks
info
objects
refs
$ docker run -d --name gitweb -p 8088:80 -v $PWD/srv:/usr/share/nginx/html:ro -v $PWD/nginx.conf:/etc/nginx/conf.d/default.conf:ro nginx:alpine >/dev/null; until curl -s -o /dev/null 127.0.0.1:8088; do sleep 0.2; done; echo up
…
up
$ curl -si 127.0.0.1:8088/private/tool.txt | grep -E "^HTTP|^WWW"
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Basic realm="lab"
$ curl -s -H "Authorization: Bearer labtoken" 127.0.0.1:8088/private/tool.txt
tool v1
```

- `map` sets `$authok` to 1 for the two accepted headers. The first is a regular expression (`~*` makes it ignore case) for `Basic` plus the base64 of `x-access-token:s3cr3t-token-123`. The second is `Bearer labtoken` exactly.
- `WWW-Authenticate` tells a client that it may retry with a username and password.
- `app.git` is a bare repository, like the SSH one, and `git update-server-info` wrote the files a Git client needs to clone it from a plain web server. `tool.txt` is used for `ADD` further down.
- The `…` stands for the lines of `nginx:alpine` being pulled.

The builder fetches from `127.0.0.1:8088` itself, in the node's network, so no `--network` flag is needed.

### No credentials

```console runnable
$ docker build -q http://127.0.0.1:8088/private/app.git 2>&1 | tail -3
ERROR: failed to build: failed to stat policy file Dockerfile.rego: failed to load cache key: error fetching default branch for repository http://127.0.0.1:8088/private/app.git: git stderr:
fatal: could not read Username for 'http://127.0.0.1:8088': terminal prompts disabled
: exit status 128
$ docker logs --since 1790702993 gitweb 2>/dev/null | grep -E '^(GET|HEAD)'
GET / 401 "-"
GET /private/tool.txt 401 "-"
GET /private/tool.txt 200 "Bearer labtoken"
GET /private/app.git/info/refs 401 "-"
```

- The last log line is the build: a request for `info/refs`, the repository's branch list, with no `Authorization` header (`"-"`), answered `401`. The three lines before it are the `curl` checks.
- Git then wanted a username, and the builder does not allow prompts: `could not read Username … terminal prompts disabled`, the same error the docs show for GitHub.
- `failed to stat policy file Dockerfile.rego` is only where the error surfaced. Buildx v0.37 first looks for a build policy next to the Dockerfile, from the build policies lesson of [[supply-chain-security]], and that was the first thing it tried to read from the repository.

### GIT_AUTH_TOKEN

```console runnable
$ GIT_AUTH_TOKEN=s3cr3t-token-123 docker build -q --secret id=GIT_AUTH_TOKEN -t sec:http http://127.0.0.1:8088/private/app.git >/dev/null && docker run --rm sec:http
private code
$ docker logs --since 1790702994 gitweb 2>/dev/null | grep -E '^(GET|HEAD)' | head -4
GET /private/app.git/info/refs 401 "-"
GET /private/app.git/info/refs 200 "basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw=="
GET /private/app.git/HEAD 200 "basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw=="
GET /private/app.git/info/refs 200 "basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw=="
$ printf %s eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw== | base64 -d; echo
x-access-token:s3cr3t-token-123
```

- `--secret id=GIT_AUTH_TOKEN` is a bare id, so the value comes from the environment variable of that name, as the section on secret sources showed.
- The first log line is the failed build from before, in the same second. The build with the token got `200` for each request.
- The header is `basic` plus base64 of `x-access-token:<token>`. The docs write it as `Basic`, but BuildKit sends lower-case `basic`. HTTP scheme names ignore case, so servers accept both. The source (from the source, `source/git/source.go`):

  ```go
  if s.token {
  	dt = []byte("basic " + base64.StdEncoding.EncodeToString(fmt.Appendf(nil, "x-access-token:%s", dt)))
  }
  gs.authArgs = []string{"-c", "http." + tokenScope(gs.src.Remote) + ".extraheader=Authorization: " + string(dt)}
  ```

  The header goes to Git as `http.<url>.extraheader`, so Git sends it only to that repository's URL. For `https://github.com/`, `tokenScope` widens it to every GitHub repository, "the same behavior actions/checkout uses" (from the source).

The token is used exactly as given, including a newline at the end of a file:

```console runnable
$ echo s3cr3t-token-123 > token-nl.txt; wc -c token-nl.txt
17 token-nl.txt
$ docker build -q --no-cache --secret id=GIT_AUTH_TOKEN,src=token-nl.txt http://127.0.0.1:8088/private/app.git 2>&1 | tail -2
fatal: could not read Username for 'http://127.0.0.1:8088': terminal prompts disabled
: exit status 128
(server log)
GET /private/app.git/info/refs 401 "basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMwo="
$ printf %s eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMwo= | base64 -d | od -c | tail -2
0000020   3   c   r   3   t   -   t   o   k   e   n   -   1   2   3  \n
0000040
```

`echo` wrote 17 bytes, the token and a newline, and the newline went into the header, so the server said no. Write token files with `printf '%s'`, or pass them with `env=` from a variable, since `$(cat file)` drops trailing newlines. The `(server log)` lines here were printed by the capture script, from the nginx log.

### GIT_AUTH_HEADER

For a provider that does not accept `x-access-token`, pass the whole header value:

```console runnable
$ GIT_AUTH_HEADER="Bearer labtoken" docker build -q --no-cache --secret id=GIT_AUTH_HEADER -t sec:http http://127.0.0.1:8088/private/app.git >/dev/null && echo built
built
$ docker logs --since 1790702995 gitweb 2>/dev/null | grep -E '^(GET|HEAD)' | head -2
GET /private/app.git/info/refs 200 "Bearer labtoken"
GET /private/app.git/HEAD 200 "Bearer labtoken"
```

The docs' GitLab example builds a Basic header from a CI job token, `GIT_AUTH_HEADER="Basic $(echo -n "gitlab-ci-token:${CI_JOB_TOKEN}" | base64)"` (from the docs). The value is sent as it is, so it must include the scheme word.

### Which secret wins

The docs add per-host secrets: "append the hostname as a suffix to the secret ID", as in `--secret id=GIT_AUTH_TOKEN.github.com,env=GITHUB_TOKEN` (from the docs). BuildKit builds the list of names to try like this (from the source, `source/git/source.go`):

```go
if gs.src.AuthHeaderSecret != "" {
	sec = append(sec, authSecret{name: gs.src.AuthHeaderSecret + "." + u.Host})
}
if gs.src.AuthTokenSecret != "" {
	sec = append(sec, authSecret{name: gs.src.AuthTokenSecret + "." + u.Host, token: true})
}
if gs.src.AuthHeaderSecret != "" {
	sec = append(sec, authSecret{name: gs.src.AuthHeaderSecret})
}
if gs.src.AuthTokenSecret != "" {
	sec = append(sec, authSecret{name: gs.src.AuthTokenSecret, token: true})
}
```

So the order is `GIT_AUTH_HEADER.<host>`, `GIT_AUTH_TOKEN.<host>`, `GIT_AUTH_HEADER`, `GIT_AUTH_TOKEN`. The loop stops at the **first secret that exists**, whether or not it works. And `u.Host` is the URL's host **with its port**. Each rule, tried against the server:

```console runnable
$ GIT_AUTH_HEADER="Bearer wrong" GIT_AUTH_TOKEN=s3cr3t-token-123 docker build -q --no-cache --secret id=GIT_AUTH_HEADER --secret id=GIT_AUTH_TOKEN http://127.0.0.1:8088/private/app.git 2>&1 | tail -3
ERROR: failed to build: failed to stat policy file Dockerfile.rego: failed to load cache key: error fetching default branch for repository http://127.0.0.1:8088/private/app.git: git stderr:
fatal: could not read Username for 'http://127.0.0.1:8088': terminal prompts disabled
: exit status 128
(server log)
GET /private/app.git/info/refs 401 "Bearer wrong"
$ TOK=s3cr3t-token-123 docker build -q --no-cache --secret id=GIT_AUTH_TOKEN.127.0.0.1,env=TOK http://127.0.0.1:8088/private/app.git 2>&1 | tail -2
fatal: could not read Username for 'http://127.0.0.1:8088': terminal prompts disabled
: exit status 128
(server log)
GET /private/app.git/info/refs 401 "-"
$ HDR="Bearer wrong" TOK=s3cr3t-token-123 docker build -q --no-cache --secret id=GIT_AUTH_HEADER,env=HDR --secret id=GIT_AUTH_TOKEN.127.0.0.1:8088,env=TOK http://127.0.0.1:8088/private/app.git >/dev/null && echo built
built
(server log)
GET /private/app.git/info/refs 200 "basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLT
GET /private/app.git/HEAD 200 "basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw=
```

1. A wrong `GIT_AUTH_HEADER` and a right `GIT_AUTH_TOKEN`: the header comes first, was sent, got `401`, and the build failed. The token was never tried.
2. `GIT_AUTH_TOKEN.127.0.0.1` did not match, because the host of `http://127.0.0.1:8088/…` is `127.0.0.1:8088`. No header was sent at all (`"-"`).
3. `GIT_AUTH_TOKEN.127.0.0.1:8088`, with the port, matched. Per-host secrets come before plain ones, so it won over the wrong plain `GIT_AUTH_HEADER`.

For `github.com` and other hosts on the standard port, the host has no port, so `GIT_AUTH_TOKEN.github.com` is right as the docs show.

```quiz
id: git-auth-order
question: "You pass `--secret id=GIT_AUTH_HEADER` holding an expired header and `--secret id=GIT_AUTH_TOKEN` holding a valid token, and build a private GitHub repository. What happens?"
options:
  - BuildKit tries the header, then falls back to the token
  - The token wins, because tokens come before headers
  - text: The build fails; the header is found first and is the only one sent
    correct: true
  - Both headers are sent and the server picks one
explain: "BuildKit looks for `GIT_AUTH_HEADER.<host>`, `GIT_AUTH_TOKEN.<host>`, `GIT_AUTH_HEADER`, `GIT_AUTH_TOKEN`, and uses the first one that exists, whether or not it works."
```

```command
id: git-token-cmd
question: "Build the private repository `https://github.com/acme-corp/app.git` as the context, passing the environment variable `GIT_AUTH_TOKEN` as the secret of the same name, with the shortest `--secret` form."
accept:
  - docker build --secret id=GIT_AUTH_TOKEN https://github.com/acme-corp/app.git
  - docker buildx build --secret id=GIT_AUTH_TOKEN https://github.com/acme-corp/app.git
pattern: '^docker (buildx )?build --secret[ =]id=GIT_AUTH_TOKEN https://github\.com/acme-corp/app\.git$'
```

### ADD of a private Git repository

The same secrets work for a Git URL in `ADD`:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ADD http://127.0.0.1:8088/private/app.git /src
RUN cat /src/README
$ docker build --progress=plain . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ fatal|ERROR" | head -3
#4 0.007 fatal: could not read Username for 'http://127.0.0.1:8088': terminal prompts disabled
#4 ERROR: error fetching default branch for repository http://127.0.0.1:8088/private/app.git: git stderr:
ERROR: failed to build: failed to solve: failed to load cache key: error fetching default branch for repository http://127.0.0.1:8088/private/app.git: git stderr:
$ GIT_AUTH_TOKEN=s3cr3t-token-123 docker build --progress=plain --secret id=GIT_AUTH_TOKEN . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ private|ERROR"
#7 0.078 private code
```

`ADD` treated the URL as a Git repository because it ends in `.git`. A URL that does not is a plain download, next.

## HTTP downloads: HTTP_AUTH_TOKEN and HTTP_AUTH_HEADER

For a file that `ADD` downloads over HTTP, the docs name two more secrets: "you can create `HTTP_AUTH_TOKEN_<host>` or `HTTP_AUTH_HEADER_<host>` secrets for use when accessing the specified host. For example `HTTP_AUTH_TOKEN_127.0.0.1=token` will make requests to `127.0.0.1` add a header `Authorization: Bearer token`" (from the docs). The docs say "`COPY` and `ADD`", but only `ADD` takes a URL.

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ADD http://127.0.0.1:8088/private/tool.txt /tool.txt
RUN cat /tool.txt
$ docker build -q --no-cache . 2>&1 | tail -1
ERROR: failed to build: failed to solve: failed to load cache key: invalid response status 401
(server log)
HEAD /private/tool.txt 401 "-"
GET /private/tool.txt 401 "-"
$ TOK=labtoken docker build -q --no-cache --secret id=HTTP_AUTH_TOKEN_127.0.0.1,env=TOK . >/dev/null && echo built
built
(server log)
HEAD /private/tool.txt 304 "Bearer labtoken"
$ HDR="Bearer labtoken" docker build --progress=plain --no-cache --secret id=HTTP_AUTH_HEADER_127.0.0.1,env=HDR . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ tool|ERROR"
#7 0.100 tool v1
```

- With no secret, the download failed with `invalid response status 401`.
- `HTTP_AUTH_TOKEN_127.0.0.1` sent `Bearer labtoken`: the word `Bearer`, not `basic` as for Git.
- `HTTP_AUTH_HEADER_127.0.0.1` sends its value as it is.
- The builder had downloaded `tool.txt` in an earlier run, so it asked with `HEAD` whether the file had changed, and `304 Not Modified` let it reuse its copy, even with `--no-cache`. The header went with that check too.

The rules differ from Git's (from the source, `source/http/source.go`):

```go
secretNames = append(secretNames, authSecret{name: HTTPAuthHeaderSecretPrefix + u.Hostname()})
secretNames = append(secretNames, authSecret{name: HTTPAuthTokenSecretPrefix + u.Hostname(), token: true})
…
for _, secret := range secretNames {
	…
		v := string(dt)
		if secret.token {
			v = "Bearer " + v
		}
		req.Header.Set("Authorization", v)
	…
}
```

- `u.Hostname()` is the host **without** the port. `HTTP_AUTH_TOKEN_127.0.0.1` matched `http://127.0.0.1:8088/…`, and the Git rule's `:8088` would not.
- The loop does not stop. When both secrets exist, both are set in turn, and the token, set last, wins.

Side by side with the Git rules:

```diagram auth-secrets
```

Both rules, tried after `tool.txt` was changed to `tool v2`:

```console runnable
$ HDR="Bearer wrong" TOK=labtoken docker build -q --no-cache --secret id=HTTP_AUTH_HEADER_127.0.0.1,env=HDR --secret id=HTTP_AUTH_TOKEN_127.0.0.1,env=TOK . >/dev/null && echo built
built
(server log)
HEAD /private/tool.txt 200 "Bearer labtoken"
GET /private/tool.txt 200 "Bearer labtoken"
$ TOK=labtoken docker build --progress=plain --no-cache --secret id=HTTP_AUTH_TOKEN_127.0.0.1:8088,env=TOK . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ tool|ERROR" | head -1
#4 ERROR: invalid response status 401
```

1. The wrong header lost to the token: the server saw only `Bearer labtoken`. `HEAD` got `200` this time, since the file had changed, and a `GET` downloaded the new one.
2. With the port in the id, the secret matched nothing, and the download failed.

```quiz
id: http-auth-both
question: "An `ADD https://files.example.com/tool.tgz` build gets `HTTP_AUTH_HEADER_files.example.com` with a wrong value and `HTTP_AUTH_TOKEN_files.example.com` with a right token. What does the server see?"
options:
  - The wrong header, so the download fails
  - text: "`Authorization: Bearer <token>`, so the download works"
    correct: true
  - Both `Authorization` headers
  - Neither, because the two secrets conflict
explain: "Unlike Git, the HTTP source sets the header for each secret that exists, header first and token second, so the token's `Bearer` value is the one sent."
```

```quiz
id: git-host-port
question: "A private repository is at `https://git.example.com:8443/acme-corp/app.git`. Which secret id does BuildKit's Git source look up for a per-host token?"
options:
  - "`GIT_AUTH_TOKEN.git.example.com`"
  - text: "`GIT_AUTH_TOKEN.git.example.com:8443`"
    correct: true
  - "`GIT_AUTH_TOKEN_git.example.com`"
  - "`HTTP_AUTH_TOKEN_git.example.com`"
explain: "The Git source appends the URL's host with its port. The `HTTP_AUTH_*` secrets for plain downloads use the hostname without the port, joined with an underscore."
```

```command
id: secret-env-cmd
question: Build the current folder, passing the value of the environment variable `NPM_TOKEN` as a secret with the id `npm`.
accept:
  - docker build --secret id=npm,env=NPM_TOKEN .
  - docker buildx build --secret id=npm,env=NPM_TOKEN .
  - docker build --secret=id=npm,env=NPM_TOKEN .
pattern: '^docker (buildx )?build --secret[ =]id=npm,env=NPM_TOKEN \.$'
```

```mistakes
- **`ARG` or `ENV` for tokens.** They end up in the history, the config, and max-mode provenance.
- **Trusting the build check.** It matches names only. `APITOKEN` passes it and leaks just the same.
- **Copying a key in and deleting it later.** The earlier layer keeps it.
- **A bare `--secret id=NAME` in CI.** It reads the variable if it is set, even empty, and otherwise a file named `NAME`. Write `env=` or `src=`.
- **`env=` pointing at an unset variable.** The step gets an empty secret and runs anyway. Test with `test -s`, or check the value in the step.
- **Echoing the secret, or running tools verbosely.** Build logs are kept, by the builder and by CI.
- **Expecting a new secret to rebuild the step.** Use `--no-cache-filter` or a build argument the step uses.
- **Forgetting `required=true`.** An optional secret or SSH mount that was not passed is skipped silently, and a skipped first SSH mount leaves `SSH_AUTH_SOCK` pointing at nothing.
- **A passphrase-protected key file with `--ssh id=key`.** Load it into `ssh-agent` and forward the agent.
- **`ssh-keyscan` in a `RUN` step, or trusting `ADD` over SSH.** Both accept whatever server answers. Keep a checked `known_hosts` with the Dockerfile.
- **A token file ending in a newline.** The newline becomes part of the header.
- **Both `GIT_AUTH_HEADER` and `GIT_AUTH_TOKEN`.** The first one found is the only one sent. And a per-host Git id needs the port, when the URL has one.
```

## Practice

```task
id: secret-demo
title: Use a secret without leaking it
goal: |
  In `~/lab/m05/secret`, create `token.txt` containing exactly `s3cr3t-token-123`, with no trailing newline. Write a Dockerfile based on `alpine:3.22` whose `RUN` step mounts the secret `api_token`, checks it is not empty, and writes its **length** to `/secret-length`. Build it as `secret-demo`, passing the secret from `token.txt`.
hints:
  - "`printf 's3cr3t-token-123' > token.txt` writes no newline."
  - "`RUN --mount=type=secret,id=api_token test -s /run/secrets/api_token && wc -c < /run/secrets/api_token > /secret-length`"
  - "`docker build --secret id=api_token,src=token.txt -t secret-demo .`"
checks:
  - name: The step saw the 16-byte secret
    run: docker run --rm secret-demo sh -c 'tr -d " " < /secret-length'
    expect: "16"
  - name: The history does not contain it
    run: docker image history --no-trunc secret-demo | grep -c 's3cr3t-token-123'
    expect: "0"
  - name: No secret file is left in the image
    run: docker run --rm secret-demo sh -c 'ls /run/secrets 2>/dev/null | wc -l'
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/m05/secret && cd /home/learner/lab/m05/secret
  printf 's3cr3t-token-123' > token.txt
  printf 'FROM alpine:3.22\nRUN --mount=type=secret,id=api_token test -s /run/secrets/api_token && wc -c < /run/secrets/api_token > /secret-length\n' > Dockerfile
  docker build --secret id=api_token,src=token.txt -t secret-demo .
  cd ~
```

```task
id: private-context
title: Build from a private Git repository
goal: |
  The button below starts `gitweb`, an nginx server on `127.0.0.1:8088` that serves the private repository `http://127.0.0.1:8088/private/app.git` and answers `401` unless it gets the right token. It also writes the token to `~/lab/m05/gitauth/token.txt`, with no trailing newline. Build that repository, as the build context, into the image `private-app`, giving the builder the token as a secret. Do not clone it yourself.
hints:
  - "The builder looks for a secret with the id `GIT_AUTH_TOKEN`."
  - "`docker build --secret id=GIT_AUTH_TOKEN,src=token.txt -t private-app http://127.0.0.1:8088/private/app.git`"
setup: |
  rm -rf /home/learner/lab/m05/gitauth && mkdir -p /home/learner/lab/m05/gitauth/srv/private && cd /home/learner/lab/m05/gitauth
  cat > nginx.conf <<'EOF'
  map $http_authorization $authok {
      default 0;
      "~*^basic eC1hY2Nlc3MtdG9rZW46czNjcjN0LXRva2VuLTEyMw==$" 1;
  }
  log_format auth '$request_method $uri $status "$http_authorization"';
  server {
      listen 80;
      access_log /dev/stdout auth;
      root /usr/share/nginx/html;
      location / {
          if ($authok = 0) {
              add_header WWW-Authenticate 'Basic realm="lab"' always;
              return 401;
          }
      }
  }
  EOF
  git init -q --bare -b main srv/private/app.git
  git clone -q srv/private/app.git work 2>/dev/null
  cd work
  echo "private code" > README
  printf 'FROM alpine:3.22\nCOPY README /\nCMD ["cat", "/README"]\n' > Dockerfile
  git add README Dockerfile
  git -c user.name=lab -c user.email=lab@example.com commit -qm init
  git push -q origin main
  cd .. && rm -rf work
  git -C srv/private/app.git update-server-info
  printf 's3cr3t-token-123' > token.txt
  docker rm -f -v gitweb >/dev/null 2>&1
  docker run -d --name gitweb -p 127.0.0.1:8088:80 -v /home/learner/lab/m05/gitauth/srv:/usr/share/nginx/html:ro -v /home/learner/lab/m05/gitauth/nginx.conf:/etc/nginx/conf.d/default.conf:ro nginx:alpine >/dev/null
  for i in $(seq 50); do curl -s -o /dev/null 127.0.0.1:8088 && break; sleep 0.2; done
checks:
  - name: The image prints the repository's README
    run: docker run --rm private-app
    expect: private code
  - name: The server saw an authorized fetch
    run: docker logs gitweb 2>/dev/null | awk '/^GET \/private\/app.git\/info\/refs 200 / {n++} END {if (n) print "authorized"; else print "none"}'
    expect: authorized
  - name: The token is not in the image
    run: docker image inspect private-app >/dev/null && (docker image history --no-trunc private-app; docker image inspect private-app) | grep -c s3cr3t-token-123
    expect: "0"
solution: |
  cd /home/learner/lab/m05/gitauth
  docker build --secret id=GIT_AUTH_TOKEN,src=token.txt -t private-app http://127.0.0.1:8088/private/app.git
  cd ~
```

```task
id: ssh-add
title: Add a repository over SSH with a key file
goal: |
  The button below starts `gitssh`, an SSH Git server on `127.0.0.1:2222` holding the repository `/srv/app.git`, and writes the private key it trusts to `~/lab/m05/ssh/id_lab`. No SSH agent is running. In `~/lab/m05/ssh/app`, write a Dockerfile based on `alpine:3.22` that puts the repository `ssh://git@127.0.0.1:2222/srv/app.git` at `/src` with `ADD`. Build it as `ssh-app`, handing the builder the key file with `--ssh`. The key must not end up in the image.
hints:
  - "`ADD ssh://git@127.0.0.1:2222/srv/app.git /src`"
  - "`--ssh default=<key file>` gives the builder a key without an agent. `ADD` over SSH always uses the id `default`."
setup: |
  rm -rf /home/learner/lab/m05/ssh && mkdir -p /home/learner/lab/m05/ssh/server /home/learner/lab/m05/ssh/app && cd /home/learner/lab/m05/ssh
  ssh-keygen -q -t ed25519 -N "" -C lab -f id_lab
  cp id_lab.pub server/authorized_keys
  cat > server/Dockerfile <<'EOF'
  FROM alpine:3.22
  RUN apk add --no-cache openssh-server git \
   && ssh-keygen -A \
   && adduser -D -s /usr/bin/git-shell git \
   && sed -i 's/^git:!/git:*/' /etc/shadow
  COPY authorized_keys /home/git/.ssh/authorized_keys
  RUN chown -R git:git /home/git/.ssh && chmod 700 /home/git/.ssh && chmod 600 /home/git/.ssh/authorized_keys \
   && git init -q --bare -b main /srv/app.git \
   && git clone -q /srv/app.git /tmp/w && cd /tmp/w \
   && echo "private code" > README \
   && git add README && git -c user.name=lab -c user.email=lab@example.com commit -qm init \
   && git push -q origin main && rm -rf /tmp/w && chown -R git:git /srv/app.git
  CMD ["/usr/sbin/sshd", "-D", "-e"]
  EOF
  docker build -q -t lab/gitssh server >/dev/null
  docker rm -f -v gitssh >/dev/null 2>&1
  docker run -d --name gitssh -p 127.0.0.1:2222:22 lab/gitssh >/dev/null
checks:
  - name: The image holds the repository at /src
    run: docker run --rm ssh-app cat /src/README
    expect: private code
  - name: The repository came in with ADD over SSH
    run: docker image history --no-trunc --format '{{.CreatedBy}}' ssh-app | grep -c '^ADD ssh://git@127.0.0.1:2222/srv/app.git'
    expect: "1"
  - name: No key file is in the image
    run: docker run --rm ssh-app sh -c 'find / -xdev -name "id_lab*" | wc -l'
    expect: "0"
  - name: The server accepted the key
    run: docker logs gitssh 2>&1 | awk '/Accepted publickey for git/ {n++} END {if (n) print "accepted"; else print "none"}'
    expect: accepted
solution: |
  cd /home/learner/lab/m05/ssh/app
  printf 'FROM alpine:3.22\nADD ssh://git@127.0.0.1:2222/srv/app.git /src\n' > Dockerfile
  docker build --ssh default=/home/learner/lab/m05/ssh/id_lab -t ssh-app .
  cd ~
```

```exercise
id: unleak
title: Stop a Dockerfile from leaking a token
prompt: |
  This Dockerfile takes a token as a build argument and leaks it into the image history. Rewrite it so the token arrives as a **secret** with the id `token`, exposed to the step as the environment variable `TOKEN`, and the build **fails** if the secret is missing. Keep what the step does: it writes `token ok` to `/token-check` when the token is 16 characters long.

  The checker builds it with `TOKEN=s3cr3t-token-123` and `--secret id=token,env=TOKEN`, then without the secret.
file: /home/learner/lab/m05/unleak/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  ARG TOKEN
  RUN [ "${#TOKEN}" -eq 16 ] && echo "token ok" > /token-check
  CMD ["cat", "/token-check"]
lint:
  - name: No ARG or ENV for the token
    not: '^(ARG|ENV) TOKEN'
  - name: Uses a secret mount
    match: '--mount=type=secret,[^ ]*id=token'
  - name: Requires the secret
    match: 'required=true'
checks:
  - name: With the secret, the image says token ok
    run: cd /home/learner/lab/m05/unleak && TOKEN=s3cr3t-token-123 docker build -q --no-cache --secret id=token,env=TOKEN -t unleak-check . >/dev/null && docker run --rm unleak-check
    expect: token ok
  - name: The token is nowhere in the history or config
    run: 'docker image inspect unleak-check >/dev/null && (docker image history --no-trunc unleak-check; docker image inspect unleak-check) | grep -c s3cr3t-token-123'
    expect: "0"
  - name: Without the secret, the build fails
    run: cd /home/learner/lab/m05/unleak && if docker build -q --no-cache -t unleak-check:nosecret . >/dev/null 2>&1; then echo built-anyway; else echo failed; fi
    expect: failed
solution: |
  FROM alpine:3.22
  RUN --mount=type=secret,id=token,env=TOKEN,required=true [ "${#TOKEN}" -eq 16 ] && echo "token ok" > /token-check
  CMD ["cat", "/token-check"]
```
