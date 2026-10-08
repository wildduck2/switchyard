---
id: cli-config-and-credentials
title: The client's configuration and credentials
summary: "The docker command has a configuration of its own, separate from the daemon's: output formats, detach keys, proxies, contexts and, above all, your registry logins. Learn what ~/.docker/config.json holds, why a login stored there is not protected, and how credential helpers keep passwords in a real secret store instead."
minutes: 14
objectives:
  - Find and change the client's configuration, including output formats and detach keys
  - Explain where `docker login` keeps credentials, and why the default is unsafe
  - Configure a credential store for every registry, or a helper for one, and fix a missing helper
sources:
  - title: "docker: configuration files"
    url: https://docs.docker.com/reference/cli/docker/#configuration-files
  - title: "docker login: credential stores"
    url: https://docs.docker.com/reference/cli/docker/login/#credential-stores
resources:
  - title: docker-credential-helpers
    url: https://github.com/docker/docker-credential-helpers
    kind: reference
    note: "The helpers for the macOS keychain, Windows Credential Manager, Secret Service and pass."
  - title: Amazon ECR credential helper
    url: https://github.com/awslabs/amazon-ecr-credential-helper
    kind: reference
    note: "A helper that fetches short-lived tokens instead of storing a password."
---

## The client's own configuration

Everything so far configured the daemon. The `docker` command, the client, reads a file of its own: **`~/.docker/config.json`**. It is per user, it does not exist until something writes to it, and the daemon never sees it.

| Key | Does |
| --- | --- |
| `auths`, `credsStore`, `credHelpers` | registry logins, and where their secrets are kept |
| `psFormat`, `imagesFormat`, `statsFormat` | the default `--format` of `docker ps`, `docker images`, `docker stats` |
| `detachKeys` | the keys that detach from an attached container, `ctrl-p,ctrl-q` by default |
| `currentContext` | the engine commands go to, from the next lesson |
| `proxies` | proxy variables for new containers and builds, from [[engine-administration]] |
| `cliPluginsExtraDirs` | more directories to look for CLI plugins in, from this module's CLI plugins lesson |
| `HttpHeaders` | extra headers on every request the client sends to the engine |

```console
$ cat ~/.docker/config.json
{
  "psFormat": "table {{.Names}}\t{{.Image}}\t{{.Status}}",
  "detachKeys": "ctrl-x,x"
}
$ docker ps
NAMES     IMAGE          STATUS
web       nginx:alpine   Up 2 minutes
```

`DOCKER_CONFIG=/some/dir` or `docker --config /some/dir` points one command at another directory, which CI jobs use to keep each job's logins apart. Two things fail quietly: a key the client does not know is ignored, and a file that is not valid JSON gets a `WARNING: Error parsing config file` and is ignored entirely, so the client falls back to its defaults.

## Headers on every request

`HttpHeaders` is the one key in that table whose effect you can read off the wire. It adds headers to every request the client makes, which is what a proxy in front of the engine needs if it authenticates or routes on one:

```json
{
  "HttpHeaders": {
    "X-From-Config": "yes"
  }
}
```

With a listener standing in for the daemon, `docker version` shows both of its requests carrying it:

```console
$ DOCKER_HOST=tcp://127.0.0.1:PORT docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
X-From-Config: yes

GET /v1.56/version HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
X-From-Config: yes
Accept-Encoding: gzip
```

Two requests, because the client pings before it asks anything: `HEAD /_ping` is how it learns the API version to use, and `/v1.56/version` is that version in the path. Without the header, those requests carry only `Host` and `User-Agent` — and `Accept-Encoding` on the one with a body to come back.

**`DOCKER_CUSTOM_HEADERS`** is the same thing without a file, as `name=value` pairs separated by commas:

```console
$ DOCKER_CUSTOM_HEADERS="X-Lab=1,X-Two=two" docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
X-Lab: 1
X-Two: two
```

A pair with no `=` stops the client before it connects to anything:

```console
$ DOCKER_CUSTOM_HEADERS="justaname" docker version
Failed to initialize: failed to set custom headers from DOCKER_CUSTOM_HEADERS environment variable: missing "=" in key=value pair: 'justaname'
$ echo $?
1
```

### The variable replaces the file, it does not add to it

This is the part worth knowing, because the opposite is the natural guess. With `X-From-Config` in `config.json` and a different header in the variable, only the variable's survives:

```console
$ DOCKER_CUSTOM_HEADERS="X-From-Env=yes" docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
X-From-Env: yes
```

`X-From-Config` is gone, though nothing asked for it to be. The variable is not merged with the file key per header name; it stands in for it. So a shell that exports `DOCKER_CUSTOM_HEADERS` for one purpose silently drops whatever `HttpHeaders` was there for — and if that was how a proxy authenticated, the symptom is a rejected request with nothing in it to say why.

### Headers the client will not let you set

Two of them it writes itself, and asking for them changes nothing:

```console
$ DOCKER_CUSTOM_HEADERS="User-Agent=lab/1.0" docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
$ DOCKER_CUSTOM_HEADERS="Host=elsewhere.test" docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
```

`User-Agent` stays the client's own, and `Host` stays the address actually dialled — it has to, since that is what the connection was made to. Neither is an error; both are ignored. If a proxy needs to see a particular `Host`, that is a job for the proxy's own configuration, not for this.

## Where a login goes

`docker login` checks a user name and password with the registry and stores them for later pushes and pulls. Pass the password on standard input, so it stays out of your shell history:

```console
$ cat password.txt | docker login localhost:5000 -u ada --password-stdin

WARNING! Your credentials are stored unencrypted in '/root/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
$ jq -c .auths ~/.docker/config.json
{"localhost:5000":{"auth":"YWRhOnMzY3JldA=="}}
$ echo YWRhOnMzY3JldA== | base64 -d
ada:s3cret
```

The warning means it. `auth` is base64, which anyone who can read the file decodes in one command, and config.json files get copied into images, backed up and pasted into bug reports. `docker logout localhost:5000` removes the entry. For Docker Hub, `docker login` without `-u` uses a device code instead: it prints a URL and a code to confirm in a browser, and no password is typed at all.

```command
id: login-stdin
question: "Log in to the registry at localhost:5000 as user ada, with the password read from standard input."
accept:
  - docker login localhost:5000 -u ada --password-stdin
  - docker login -u ada --password-stdin localhost:5000
  - docker login localhost:5000 --username ada --password-stdin
  - docker login --username ada --password-stdin localhost:5000
pattern: '^docker login (localhost:5000 )?(-u|--username)[ =]ada --password-stdin( localhost:5000)?$'
placeholder: docker login …
```

## Credential helpers

A **credential helper** is a program named `docker-credential-<name>` that keeps secrets somewhere safer: the macOS keychain (`osxkeychain`), Windows Credential Manager (`wincred`), the Secret Service of a Linux desktop (`secretservice`), `pass`, or a cloud's token service (`ecr-login`, `gcloud`). Two keys choose one:

- **`credsStore`** names the helper for every registry. Docker Desktop sets it to `desktop`.
- **`credHelpers`** maps single registries to helpers, and wins over `credsStore` for them: `{"123456789012.dkr.ecr.eu-west-1.amazonaws.com": "ecr-login"}`.

With a helper, config.json keeps only an empty entry under `auths`, so the client knows you logged in, and the secret lives in the helper.

```diagram credential-helpers
The client asks credHelpers for the registry first, then credsStore, and only without either writes the password into config.json.
```

The protocol is small enough to write a helper in shell. The client runs the helper with one argument and talks JSON on standard input and output:

| Argument | Reads | Writes |
| --- | --- | --- |
| `store` | `{"ServerURL": …, "Username": …, "Secret": …}` | nothing |
| `get` | the server, such as `localhost:5000` | the same JSON, or `credentials not found in native keychain` and exit 1 |
| `erase` | the server | nothing |
| `list` | nothing | `{"server": "username", …}` |

This one keeps credentials in a file only root can read, which is no safer than config.json but shows every step; your node has it as `/usr/local/bin/docker-credential-file` in the practice task:

```sh
#!/bin/sh
# docker-credential-file: keeps credentials in a file only root can read
f=/root/.docker/file-creds.json
[ -f "$f" ] || { echo '{}' > "$f"; chmod 600 "$f"; }
case "$1" in
  store) jq --argjson c "$(cat)" '.[$c.ServerURL] = $c' "$f" > "$f.new" && mv "$f.new" "$f" ;;
  get) url=$(cat); jq -e --arg u "$url" '.[$u] // empty' "$f" || { echo "credentials not found in native keychain"; exit 1; } ;;
  erase) url=$(cat); jq --arg u "$url" 'del(.[$u])' "$f" > "$f.new" && mv "$f.new" "$f" ;;
  list) jq 'map_values(.Username)' "$f" ;;
  *) exit 1 ;;
esac
```

`docker login` calls `store`, and every push or pull to that registry calls `get`.

### A helper that is not there

A config.json copied from a laptop with Docker Desktop brings `"credsStore": "desktop"` along. Where `docker-credential-desktop` does not exist, every pull fails, even of public images, because the client asks the helper before it pulls anything:

```console
$ docker pull busybox
error getting credentials - err: exec: "docker-credential-desktop": executable file not found in $PATH, out: ``
```

Remove the key, or install the helper it names.

```quiz
id: store-or-helpers
question: "config.json has `\"credsStore\": \"pass\"` and `\"credHelpers\": {\"ghcr.io\": \"gh\"}`. Which helper does `docker pull ghcr.io/org/api` use, and which does `docker pull registry.lab:5000/app`?"
options:
  - text: "gh for ghcr.io, and pass for registry.lab:5000"
    correct: true
  - text: "pass for both, because credsStore applies to every registry"
    why: "credHelpers is checked first for the registry it names."
  - text: "gh for ghcr.io, and none for registry.lab:5000, which is read from auths"
    why: "credsStore covers every registry credHelpers does not name."
explain: "credHelpers per registry first, then credsStore, then the base64 entries in auths."
```

```quiz
id: base64
question: "A teammate pasted their ~/.docker/config.json into a ticket. It has `\"auths\": {\"registry.lab:5000\": {\"auth\": \"…\"}}` and no credsStore. What should happen now?"
options:
  - text: "Change that registry password: the auth value decodes to the user name and password"
    correct: true
  - text: "Nothing: the value is an encrypted token"
    why: "It is base64 of user:password, which `base64 -d` reverses."
  - text: "Run `docker logout` on their machine, which revokes the token"
    why: "logout only removes the local copy. Whoever read the ticket still has the password."
explain: "Without a credential helper, config.json holds usable passwords."
```

## Practice

```task
id: keep-secrets-out
title: A login that stays out of config.json
goal: |
  A registry that requires a login runs on your node at `localhost:5000`; the user is **ada**, with the password in `/root/lab/cli/password.txt`. The helper from this lesson is installed as `docker-credential-file`. Make the client use that helper for `localhost:5000` only, log in as ada, and pull `localhost:5000/team/tools:1`. config.json must not contain the password.
hints:
  - "`credHelpers` maps one registry to a helper: `{\"credHelpers\": {\"localhost:5000\": \"file\"}}`."
  - "Log in after changing config.json, with `--password-stdin`."
setup: |
  mkdir -p /root/lab/cli
  docker rm -f registry >/dev/null 2>&1
  rm -rf /root/.docker/config.json /root/.docker/file-creds.json
  cat > /usr/local/bin/docker-credential-file <<'EOF'
  #!/bin/sh
  # docker-credential-file: keeps credentials in a file only root can read
  f=/root/.docker/file-creds.json
  [ -f "$f" ] || { echo '{}' > "$f"; chmod 600 "$f"; }
  case "$1" in
    store) jq --argjson c "$(cat)" '.[$c.ServerURL] = $c' "$f" > "$f.new" && mv "$f.new" "$f" ;;
    get) url=$(cat); jq -e --arg u "$url" '.[$u] // empty' "$f" || { echo "credentials not found in native keychain"; exit 1; } ;;
    erase) url=$(cat); jq --arg u "$url" 'del(.[$u])' "$f" > "$f.new" && mv "$f.new" "$f" ;;
    list) jq 'map_values(.Username)' "$f" ;;
    *) exit 1 ;;
  esac
  EOF
  chmod +x /usr/local/bin/docker-credential-file
  echo correct-horse > /root/lab/cli/password.txt
  htpasswd -Bbn ada correct-horse > /root/lab/cli/htpasswd
  docker run -d --name registry -p 5000:5000 -v /root/lab/cli/htpasswd:/auth/htpasswd:ro -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null
  for i in $(seq 1 20); do [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:5000/v2/)" = 401 ] && break; sleep 0.5; done
  # an image in the registry, pushed with a throwaway client configuration
  docker pull -q alpine >/dev/null
  docker tag alpine localhost:5000/team/tools:1
  t=$(mktemp -d)
  DOCKER_CONFIG=$t docker login localhost:5000 -u ada --password-stdin < /root/lab/cli/password.txt >/dev/null 2>&1
  DOCKER_CONFIG=$t docker push -q localhost:5000/team/tools:1 >/dev/null
  rm -rf "$t"
  docker rmi localhost:5000/team/tools:1 >/dev/null
checks:
  - name: config.json sends localhost:5000 to the file helper
    run: jq -r '.credHelpers["localhost:5000"]' /root/.docker/config.json
    expect: file
  - name: config.json holds no password
    run: jq '[.. | .auth? | select(. != null)] | length' /root/.docker/config.json
    expect: "0"
  - name: The helper has ada's login
    run: echo localhost:5000 | docker-credential-file get | jq -r .Username
    expect: ada
  - name: Pulls from localhost:5000 work
    run: docker rmi localhost:5000/team/tools:1 >/dev/null 2>&1; docker pull -q localhost:5000/team/tools:1
    expect: localhost:5000/team/tools:1
solution: |
  mkdir -p ~/.docker
  echo '{"credHelpers": {"localhost:5000": "file"}}' > ~/.docker/config.json
  docker login localhost:5000 -u ada --password-stdin < /root/lab/cli/password.txt
  docker pull localhost:5000/team/tools:1
```

```task
id: missing-helper
title: A configuration from someone's laptop
goal: |
  `/root/.docker/config.json` was copied from a laptop with Docker Desktop, and now `docker pull busybox` fails. Make pulls work again, and keep the file's `psFormat` and `detachKeys` settings.
hints:
  - "Read the error: which program does the client try to run?"
  - "`jq 'del(.credsStore)'` removes one key and keeps the rest."
setup: |
  mkdir -p /root/.docker
  printf '%s\n' '{' '  "credsStore": "desktop",' '  "psFormat": "table {{.Names}}\t{{.Status}}",' '  "detachKeys": "ctrl-x,x"' '}' > /root/.docker/config.json
  docker rmi busybox >/dev/null 2>&1 || true
checks:
  - name: docker pull busybox works
    run: docker pull -q busybox
    expect: docker.io/library/busybox:latest
  - name: psFormat and detachKeys are kept
    run: jq -c '[.psFormat, .detachKeys]' /root/.docker/config.json
    expect: '["table {{.Names}}\t{{.Status}}","ctrl-x,x"]'
solution: |
  jq 'del(.credsStore)' ~/.docker/config.json > /tmp/c.json && mv /tmp/c.json ~/.docker/config.json
  docker pull busybox
```

```mistakes Common mistakes
- **Believing config.json's `auth` is encrypted.** It is base64 of user:password.
- **`docker login -p` in scripts.** The password lands in shell history and process lists; use `--password-stdin`.
- **Copying config.json between machines.** It brings `credsStore` values for helpers the other machine may not have, and every pull fails.
- **Baking config.json into an image.** Anyone who pulls the image reads your registry password; use build secrets, as [[buildkit-builds]] shows.
```
