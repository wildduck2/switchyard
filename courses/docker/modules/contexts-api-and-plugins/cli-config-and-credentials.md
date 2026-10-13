---
id: cli-config-and-credentials
title: The client's configuration and credentials
summary: "The docker command has a configuration of its own, separate from the daemon's: output formats, detach keys, proxies, contexts and, above all, your registry logins. Learn what ~/.docker/config.json holds, why a login stored there is not protected, and how credential helpers keep passwords in a real secret store instead."
minutes: 30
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

```console runnable
$ cat ~/.docker/config.json
{
  "psFormat": "table {{.Names}}\t{{.Image}}\t{{.Status}}",
  "nosuchkey": "hello"
}
$ docker ps
NAMES     IMAGE          STATUS
web       nginx:alpine   Up 1 second
$ docker ps --format '{{.Names}}'
web
```

A default, not a lock: an explicit `--format` on the command line still wins. The three format keys work the same way, on the three commands whose output is widest:

```console runnable
$ cat ~/.docker/config.json
{"imagesFormat": "table {{.Repository}}\t{{.Size}}", "statsFormat": "table {{.Name}}\t{{.MemUsage}}"}
$ docker images
REPOSITORY   SIZE
nginx        93.9MB
$ docker stats --no-stream
NAME      MEM USAGE / LIMIT
web       4.773MiB / 1.926GiB
```

Note what the first example does **not** print. `nosuchkey` is not a key of this file, and there is no warning, no error and no exit status to say so - a misspelled `psFormat` or `credsStore` simply does nothing, for ever. Check a key against the reference rather than against the client's silence.

A file that is not valid JSON is the other way round - it says so, on every command, and carries on:

```console runnable
$ cat ~/.docker/config.json
{ "psFormat":
$ docker ps
WARNING: Error parsing config file (/home/learner/.docker/config.json): unexpected EOF
CONTAINER ID   IMAGE          COMMAND                  CREATED         STATUS         PORTS     NAMES
94453db29b11   nginx:alpine   "/docker-entrypoint.…"   3 seconds ago   Up 2 seconds   80/tcp    web
$ echo $?
0
$ docker version -f '{{.Client.Version}}'
WARNING: Error parsing config file (/home/learner/.docker/config.json): unexpected EOF
29.8.1
```

Exit `0`, the whole file ignored, defaults used, and the warning on **stderr** - so a command whose output you are capturing works and a command that needed `credsStore` or `proxies` from that file does not, with one line of explanation that a pipeline throws away. A broken `config.json` is a configuration that has silently reverted, not a failure.

`DOCKER_CONFIG=/some/dir` or `docker --config /some/dir` points one command at another **directory** - the file inside it is always `config.json` - which CI jobs use to keep each job's logins apart:

```console runnable
$ docker ps | head -1                              # ~/.docker/config.json: psFormat {{.Names}}
NAMES
$ DOCKER_CONFIG=/home/learner/lab/alt docker ps | head -1   # alt/config.json: {{.ID}}\t{{.Names}}
CONTAINER ID   NAMES
$ docker --config /home/learner/lab/alt ps | head -1
CONTAINER ID   NAMES
$ DOCKER_CONFIG=/home/learner/lab/empty docker ps | head -1
CONTAINER ID   IMAGE          COMMAND                  CREATED         STATUS         PORTS     NAMES
```

A directory with no `config.json` in it is not an error either: the client uses its defaults, which is what makes `DOCKER_CONFIG=$(mktemp -d)` a clean way to run one command as if nothing had ever been configured.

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

```console runnable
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

```console runnable
$ DOCKER_CUSTOM_HEADERS="X-Lab=1,X-Two=two" docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
X-Lab: 1
X-Two: two
```

A pair with no `=` stops the client before it connects to anything:

```console runnable
$ DOCKER_CUSTOM_HEADERS="justaname" docker version
Failed to initialize: failed to set custom headers from DOCKER_CUSTOM_HEADERS environment variable: missing "=" in key=value pair: 'justaname'
$ echo $?
1
```

### The variable replaces the file, it does not add to it

This is the part worth knowing, because the opposite is the natural guess. With `X-From-Config` in `config.json` and a different header in the variable, only the variable's survives:

```console runnable
$ DOCKER_CUSTOM_HEADERS="X-From-Env=yes" docker version
HEAD /_ping HTTP/1.1
Host: 127.0.0.1:PORT
User-Agent: Docker-Client/29.8.1 (linux)
X-From-Env: yes
```

`X-From-Config` is gone, though nothing asked for it to be. The variable is not merged with the file key per header name; it stands in for it. So a shell that exports `DOCKER_CUSTOM_HEADERS` for one purpose silently drops whatever `HttpHeaders` was there for — and if that was how a proxy authenticated, the symptom is a rejected request with nothing in it to say why.

### Headers the client will not let you set

Two of them it writes itself, and asking for them changes nothing:

```console runnable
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

Here is the whole of it against a registry that actually requires a login - `registry:3` with `REGISTRY_AUTH=htpasswd`. Before logging in, it refuses, and the refusal is worth recognising:

```console runnable
$ curl -si http://127.0.0.1:5100/v2/ | head -4
HTTP/1.1 401 Unauthorized
Content-Type: application/json
Docker-Distribution-Api-Version: registry/2.0
Www-Authenticate: Basic realm="lab realm"
$ docker push 127.0.0.1:5100/lab/n:1
d766d06974fa: Unavailable
push access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
$ echo $?
1
```

"Repository does not exist **or** may require authorization" is one message for two causes, because the registry answers `401` either way - it will not tell an anonymous client whether a repository exists. A push that fails like this is far more often a missing login than a missing repository.

Then the login, with the password on standard input so it stays out of your shell history:

```console runnable
$ cat password.txt | docker login 127.0.0.1:5100 -u ada --password-stdin

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
$ jq -c .auths ~/.docker/config.json
{"127.0.0.1:5100":{"auth":"YWRhOmxhYnBhc3M="}}
$ echo YWRhOmxhYnBhc3M= | base64 -d
ada:labpass
$ docker push 127.0.0.1:5100/lab/n:1
1: digest: sha256:84dd96a0337a… size: 1778
$ echo $?
0
```

The warning means it. `auth` is base64, which anyone who can read the file decodes in one command, and config.json files get copied into images, backed up and pasted into bug reports.

Two details of the storage are worth knowing before you script around it. A **failed** login does not disturb a stored one:

```console runnable
$ echo wrongpass | docker login 127.0.0.1:5100 -u ada --password-stdin
Error response from daemon: login attempt to http://127.0.0.1:5100/v2/ failed with status: 401 Unauthorized
$ echo $?
1
$ jq -r '.auths | keys | join(",")' ~/.docker/config.json
127.0.0.1:5100
```

The entry from the successful login is still there, so a typo in a CI secret fails the login step and leaves the job pushing with the previous credentials - green where you would want red. And `logout` really does remove it, which you can see in the push that follows:

```console runnable
$ docker logout 127.0.0.1:5100
Removing login credentials for 127.0.0.1:5100
$ jq -c .auths ~/.docker/config.json
{}
$ docker push 127.0.0.1:5100/lab/n:1
push access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
```

For Docker Hub, `docker login` without `-u` uses a device code instead: it prints a URL and a code to confirm in a browser, and no password is typed at all.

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

This one keeps credentials in a file only its owner can read, which is no safer than config.json but shows every step; your node has it as `/usr/local/bin/docker-credential-file` in the practice task:

```sh
#!/bin/sh
# docker-credential-file: keeps credentials in a file only its owner can read
f=/home/learner/.docker/file-creds.json
[ -f "$f" ] || { echo '{}' > "$f"; chmod 600 "$f"; }
case "$1" in
  store) jq --argjson c "$(cat)" '.[$c.ServerURL] = $c' "$f" > "$f.new" && mv "$f.new" "$f" ;;
  get) url=$(cat); jq -e --arg u "$url" '.[$u] // empty' "$f" || { echo "credentials not found in native keychain"; exit 1; } ;;
  erase) url=$(cat); jq --arg u "$url" 'del(.[$u])' "$f" > "$f.new" && mv "$f.new" "$f" ;;
  list) jq 'map_values(.Username)' "$f" ;;
  *) exit 1 ;;
esac
```

`docker login` calls `store`, and every push or pull to that registry calls `get`. With `"credsStore": "file"` in place, the same login writes its secret somewhere else entirely:

```console runnable
$ cat password.txt | docker login 127.0.0.1:5100 -u ada --password-stdin
Login Succeeded
$ cat ~/.docker/config.json
{
	"auths": {
		"127.0.0.1:5100": {}
	},
	"credsStore": "file"
}
$ cat ~/.docker/file-creds.json
{
  "127.0.0.1:5100": {
    "ServerURL": "127.0.0.1:5100",
    "Username": "ada",
    "Secret": "labpass"
  }
}
```

There is the empty entry the text above promised: `"127.0.0.1:5100": {}` with no `auth` key. That entry is not decoration - it is how the client knows which registries you have logged in to, since it cannot ask a helper to enumerate them during a pull. And no warning was printed this time, because there is nothing unencrypted in `config.json` to warn about.

Watching the helper's own arguments shows the protocol at work. Adding one line to the script - `echo "$(date +%T) called with: $1" >> ~/.docker/helper.log` - and then logging in, pushing, and logging out:

```console runnable
$ docker push 127.0.0.1:5100/lab/n:1
1: digest: sha256:84dd96a0337a… size: 1778
$ docker logout 127.0.0.1:5100
Removing login credentials for 127.0.0.1:5100
$ cat ~/.docker/helper.log
15:30:47 called with: store
15:30:47 called with: get
15:30:47 called with: erase
$ cat ~/.docker/file-creds.json
{}
```

`store` from the login, `get` from the push, `erase` from the logout - one call each, and the file is empty again. `list` is the one the client almost never uses; `docker login` and `docker logout` are the only commands that write.

### The mode this helper claims, and the mode it has

That script's first line says "keeps credentials in a file only its owner can read", and it is wrong after the first store. Check it twice:

```console runnable
$ ls -l ~/.docker/file-creds.json          # just created, before anything is stored
-rw-------  /home/learner/.docker/file-creds.json
$ echo '{"ServerURL":"127.0.0.1:5100","Username":"ada","Secret":"labpass"}' | docker-credential-file store
$ ls -l ~/.docker/file-creds.json
-rw-r--r--  /home/learner/.docker/file-creds.json
```

`600` became `644`, and nothing in the script changed a mode. The cause is the line that stores: `jq … "$f" > "$f.new" && mv "$f.new" "$f"`. The redirect creates `$f.new` fresh, with the shell's umask - `0022` here, so `666 & ~022` = `644` - and `mv` replaces the old inode with that new file, mode and all. The `chmod 600` ran once, on a file that no longer exists. Every password this helper has ever stored is world-readable.

It is the same mechanism as the single-file bind mount in [[compose-in-depth]]: write-to-temp-and-rename gives you a **new inode**, and anything attached to the old one - a mode, a mount, an open file handle - is attached to nothing. The fix is to set the mode on the file that survives:

```sh
umask 077                                                   # new files are 600
[ -f "$f" ] || echo '{}' > "$f"
store) jq --argjson c "$(cat)" '.[$c.ServerURL] = $c' "$f" > "$f.new" \
         && mv "$f.new" "$f" && chmod 600 "$f" ;;
```

```console runnable
$ echo '{"ServerURL":"x","Username":"u","Secret":"s"}' | docker-credential-file2 store
$ ls -l ~/.docker/f2.json
-rw-------  /home/learner/.docker/f2.json
```

Which is the real lesson of writing your own helper: the protocol is four verbs and an afternoon, and the security is entirely in the part the protocol says nothing about.

### Which helper answers

`credHelpers` before `credsStore` is easy to assert and easy to prove. Two helpers that record their own name, `credsStore: one` with `credHelpers: {"127.0.0.1:5100": "two"}`:

```console runnable
$ docker push 127.0.0.1:5100/lab/n:1          # the registry credHelpers names
$ cat ~/.docker/which.log
15:30:47 helper-two ran: get
$ docker pull 127.0.0.1:5000/nothing:1        # a registry it does not name
$ cat ~/.docker/which.log
15:30:47 helper-one ran: get
```

One entry each, and the right one every time. Note the second case: `credsStore` is consulted for a registry that has **no** stored credentials at all, because the client cannot know that until it asks. Which is why the next section's failure happens on a public pull.

### A helper that is not there

A config.json copied from a laptop with Docker Desktop brings `"credsStore": "desktop"` along. Where `docker-credential-desktop` does not exist, every pull fails, even of public images, because the client asks the helper before it pulls anything:

```console runnable
$ docker pull busybox
error getting credentials - err: exec: "docker-credential-desktop": executable file not found in $PATH, out: ``
$ echo $?
1
```

Remove the key, or install the helper it names. `docker logout` keeps working while it is missing - it has nothing to ask the helper for - so you can clean up a config you cannot pull with:

```console runnable
$ docker logout 127.0.0.1:5100
Removing login credentials for 127.0.0.1:5100
```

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
  A registry that requires a login runs on your node at `localhost:5000`; the user is **ada**, with the password in `~/lab/cli/password.txt`. The helper from this lesson is installed as `docker-credential-file`. Make the client use that helper for `localhost:5000` only, log in as ada, and pull `localhost:5000/team/tools:1`. config.json must not contain the password.
hints:
  - "`credHelpers` maps one registry to a helper: `{\"credHelpers\": {\"localhost:5000\": \"file\"}}`."
  - "Log in after changing config.json, with `--password-stdin`."
setup: |
  mkdir -p /home/learner/lab/cli
  docker rm -f registry >/dev/null 2>&1
  rm -rf /home/learner/.docker/config.json /home/learner/.docker/file-creds.json
  sudo tee /usr/local/bin/docker-credential-file >/dev/null <<'EOF'
  #!/bin/sh
  # docker-credential-file: keeps credentials in a file only its owner can read
  f=/home/learner/.docker/file-creds.json
  [ -f "$f" ] || { echo '{}' > "$f"; chmod 600 "$f"; }
  case "$1" in
    store) jq --argjson c "$(cat)" '.[$c.ServerURL] = $c' "$f" > "$f.new" && mv "$f.new" "$f" ;;
    get) url=$(cat); jq -e --arg u "$url" '.[$u] // empty' "$f" || { echo "credentials not found in native keychain"; exit 1; } ;;
    erase) url=$(cat); jq --arg u "$url" 'del(.[$u])' "$f" > "$f.new" && mv "$f.new" "$f" ;;
    list) jq 'map_values(.Username)' "$f" ;;
    *) exit 1 ;;
  esac
  EOF
  sudo chmod +x /usr/local/bin/docker-credential-file
  echo correct-horse > /home/learner/lab/cli/password.txt
  htpasswd -Bbn ada correct-horse > /home/learner/lab/cli/htpasswd
  docker run -d --name registry -p 5000:5000 -v /home/learner/lab/cli/htpasswd:/auth/htpasswd:ro -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null
  for i in $(seq 1 20); do [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:5000/v2/)" = 401 ] && break; sleep 0.5; done
  # an image in the registry, pushed with a throwaway client configuration
  docker pull -q alpine >/dev/null
  docker tag alpine localhost:5000/team/tools:1
  t=$(mktemp -d)
  DOCKER_CONFIG=$t docker login localhost:5000 -u ada --password-stdin < /home/learner/lab/cli/password.txt >/dev/null 2>&1
  DOCKER_CONFIG=$t docker push -q localhost:5000/team/tools:1 >/dev/null
  rm -rf "$t"
  docker rmi localhost:5000/team/tools:1 >/dev/null
checks:
  - name: config.json sends localhost:5000 to the file helper
    run: jq -r '.credHelpers["localhost:5000"]' /home/learner/.docker/config.json
    expect: file
  - name: config.json holds no password
    run: jq '[.. | .auth? | select(. != null)] | length' /home/learner/.docker/config.json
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
  docker login localhost:5000 -u ada --password-stdin < /home/learner/lab/cli/password.txt
  docker pull localhost:5000/team/tools:1
```

```task
id: missing-helper
title: A configuration from someone's laptop
goal: |
  `~/.docker/config.json` was copied from a laptop with Docker Desktop, and now `docker pull busybox` fails. Make pulls work again, and keep the file's `psFormat` and `detachKeys` settings.
hints:
  - "Read the error: which program does the client try to run?"
  - "`jq 'del(.credsStore)'` removes one key and keeps the rest."
setup: |
  mkdir -p /home/learner/.docker
  printf '%s\n' '{' '  "credsStore": "desktop",' '  "psFormat": "table {{.Names}}\t{{.Status}}",' '  "detachKeys": "ctrl-x,x"' '}' > /home/learner/.docker/config.json
  docker rmi busybox >/dev/null 2>&1 || true
checks:
  - name: docker pull busybox works
    run: docker pull -q busybox
    expect: docker.io/library/busybox:latest
  - name: psFormat and detachKeys are kept
    run: jq -c '[.psFormat, .detachKeys]' /home/learner/.docker/config.json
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
- **Misspelling a key.** An unknown key is ignored in silence - no warning, no exit status - so a typo in `credsStore` or `psFormat` never announces itself.
- **Ignoring `WARNING: Error parsing config file`.** The whole file is discarded and the command succeeds with defaults, on stderr, where a pipeline loses it.
- **Treating a failed `docker login` as a cleared one.** The previous credentials stay in `auths`, so a CI job with a bad secret keeps pushing with the old one.
- **Writing a credential helper with `> tmp && mv`.** The rename installs a new inode with your umask's mode, so the `chmod 600` you ran at creation applies to a file that no longer exists. Set `umask 077` and `chmod` after the `mv`.
- **Reading "push access denied, repository does not exist or may require authorization" as a missing repository.** The registry returns `401` for both cases on purpose; check whether you are logged in first.
```
