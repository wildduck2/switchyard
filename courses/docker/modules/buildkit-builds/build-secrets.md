---
id: build-secrets
title: Build secrets
summary: Builds often need a credential, to download a private package or call an internal API. Passed the wrong way, that credential is baked into the image for anyone to read. Learn why `ARG` and `ENV` leak, and how secret mounts give a step a secret that leaves no trace in layers, history or cache.
minutes: 14
objectives:
  - Show how a secret passed with `ARG` or `ENV` can be recovered from an image
  - Pass secrets with `--secret` from a file or an environment variable
  - Consume them with `RUN --mount=type=secret`, as a file or as an environment variable
  - Know that secrets do not invalidate the cache, and what `required=true` does
sources:
  - title: Build secrets
    url: https://docs.docker.com/build/building/secrets/
  - title: "Dockerfile reference: RUN --mount=type=secret"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypesecret
  - title: SecretsUsedInArgOrEnv
    url: https://docs.docker.com/reference/build-checks/secrets-used-in-arg-or-env/
resources:
  - title: "docker buildx build: --secret"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#secret
    kind: reference
    note: "Every form of the --secret flag: file sources, environment sources and types."
  - title: "Build cache invalidation: build secrets"
    url: https://docs.docker.com/build/cache/invalidation/#build-secrets
    kind: docs
    note: "Why changing a secret does not rebuild a step, and the build-argument trick to force it."
  - title: "Docker Security Cheat Sheet (OWASP)"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "A checklist of container hardening rules, including keeping secrets out of images."
  - title: "GitHub Actions: secrets in builds"
    url: https://docs.docker.com/build/ci/github-actions/secrets/
    kind: docs
    note: "Passing CI secrets to docker build safely."
---

## How secrets leak

It is tempting to pass a token like any other setting:

```dockerfile
FROM alpine:3.22
ARG API_TOKEN
RUN wget --header "Authorization: Bearer $API_TOKEN" -O /data.json https://internal.example/data
```

The build works, and the token is now part of the image's history, readable by anyone who can pull it:

```console
$ docker build --build-arg API_TOKEN=s3cr3t-token-123 -t leaky .
$ docker image history --no-trunc leaky | grep -o 'API_TOKEN=[^ ]*'
API_TOKEN=s3cr3t-token-123
```

`ENV` is worse: the value sits in the image configuration and in every container's environment. `COPY`ing a key file and deleting it later leaves it in the earlier layer, as [[writing-dockerfiles]] showed. Docker's `SecretsUsedInArgOrEnv` build check warns when an `ARG` or `ENV` name looks like a secret.

## Secret mounts

A secret mount hands a secret to **one** `RUN` step, in a temporary file that is never written to a layer, never recorded in the history, and never stored in the build cache. It takes two halves:

**1. Pass it to the build**, from a file or from an environment variable:

```sh
docker build --secret id=api_token,src=token.txt .
API_TOKEN=s3cr3t-token-123 docker build --secret id=api_token,env=API_TOKEN .
```

**2. Consume it in the Dockerfile**:

```dockerfile
FROM alpine:3.22
# as a file at /run/secrets/api_token
RUN --mount=type=secret,id=api_token \
    wget --header "Authorization: Bearer $(cat /run/secrets/api_token)" -O /data.json https://internal.example/data

# or as an environment variable, for this step only
RUN --mount=type=secret,id=api_token,env=API_TOKEN \
    ./fetch-data.sh
```

```diagram build-mounts
```

Options on the mount:

- `target=/path` puts the file somewhere other than `/run/secrets/<id>`.
- `env=NAME` exposes it as an environment variable instead of a file.
- `required=true` fails the build if the secret was not passed. By default a missing secret simply means a missing file, which your command may not notice.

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

## Secrets and the cache

Because secret values are not part of the cache, **changing a secret does not rerun the step**. The build reuses the cached layer, which was made with the old value. That is usually what you want: an expired token should not trigger a full rebuild. When you do need to rerun, change a build argument the step depends on:

```dockerfile
ARG CACHEBUST
RUN --mount=type=secret,id=api_token,env=API_TOKEN ./fetch-data.sh
```

```sh
docker build --secret id=api_token,env=API_TOKEN --build-arg CACHEBUST=$(date +%s) .
```

```tip SSH keys
For private Git repositories, `--ssh default` forwards your SSH agent to the build, and `RUN --mount=type=ssh git clone git@github.com:org/private.git` uses it. The key itself never enters the build.
```

```quiz
id: secret-cache
question: You rotate a token and rebuild. The step that uses it as a secret mount shows `CACHED`. Why?
options:
  - The secret was not passed
  - text: Secret values are not part of the cache key, so the step is reused
    correct: true
  - Secrets are stored in the cache
  - The builder is broken
explain: Force a rerun by changing a build argument the step uses, such as a CACHEBUST argument.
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
- **`ARG` or `ENV` for tokens.** They end up in the history or the config.
- **Copying a key in and deleting it later.** The earlier layer keeps it.
- **Echoing the secret in a `RUN` step.** Build logs can be stored and shared. Do not print it.
- **Expecting a new secret to rebuild the step.** Add a build argument to force it.
- **Forgetting `required=true`** for steps that must not run without the secret.
```

## Practice

```task
id: secret-demo
title: Use a secret without leaking it
goal: |
  In `/root/lab/m05/secret`, create `token.txt` containing exactly `s3cr3t-token-123`, with no trailing newline. Write a Dockerfile based on `alpine:3.22` whose `RUN` step mounts the secret `api_token`, checks it is not empty, and writes its **length** to `/secret-length`. Build it as `secret-demo`, passing the secret from `token.txt`.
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
  mkdir -p /root/lab/m05/secret && cd /root/lab/m05/secret
  printf 's3cr3t-token-123' > token.txt
  printf 'FROM alpine:3.22\nRUN --mount=type=secret,id=api_token test -s /run/secrets/api_token && wc -c < /run/secrets/api_token > /secret-length\n' > Dockerfile
  docker build --secret id=api_token,src=token.txt -t secret-demo .
  cd /root
```

```exercise
id: unleak
title: Stop a Dockerfile from leaking a token
prompt: |
  This Dockerfile takes a token as a build argument and leaks it into the image history. Rewrite it so the token arrives as a **secret** with the id `token`, exposed to the step as the environment variable `TOKEN`, and the build **fails** if the secret is missing. Keep what the step does: it writes `token ok` to `/token-check` when the token is 16 characters long.

  The checker builds it with `TOKEN=s3cr3t-token-123` and `--secret id=token,env=TOKEN`, then without the secret.
file: /root/lab/m05/unleak/Dockerfile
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
    run: cd /root/lab/m05/unleak && TOKEN=s3cr3t-token-123 docker build -q --no-cache --secret id=token,env=TOKEN -t unleak-check . >/dev/null && docker run --rm unleak-check
    expect: token ok
  - name: The token is nowhere in the history or config
    run: 'docker image inspect unleak-check >/dev/null && (docker image history --no-trunc unleak-check; docker image inspect unleak-check) | grep -c s3cr3t-token-123'
    expect: "0"
  - name: Without the secret, the build fails
    run: cd /root/lab/m05/unleak && if docker build -q --no-cache -t unleak-check:nosecret . >/dev/null 2>&1; then echo built-anyway; else echo failed; fi
    expect: failed
solution: |
  FROM alpine:3.22
  RUN --mount=type=secret,id=token,env=TOKEN,required=true [ "${#TOKEN}" -eq 16 ] && echo "token ok" > /token-check
  CMD ["cat", "/token-check"]
```
