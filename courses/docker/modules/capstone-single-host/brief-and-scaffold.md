---
id: brief-and-scaffold
title: Brief and scaffold
summary: The capstone starts the way real work does, with a short brief. Turn each requirement into a Docker decision, plan the services, networks, storage, secrets and ports before writing any YAML, then lay out the project and write the parts that are not Docker at all, the API code, the proxy configuration and the token.
minutes: 23
objectives:
  - Turn each requirement of a brief into a concrete Docker decision
  - Plan services, networks, volumes, secrets and published ports before writing YAML
  - Lay out a project so that secrets can never end up in a build context
  - Create a secret file that exactly one container user can read
  - "Check an isolation claim rather than trusting it: name resolution, routing tables, context listings"
sources:
  - title: The Compose application model
    url: https://docs.docker.com/compose/intro/compose-application-model/
  - title: Multi-container applications
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/multi-container-applications/
  - title: "Compose file reference: secrets"
    url: https://docs.docker.com/reference/compose-file/secrets/
resources:
  - title: "The Twelve-Factor App"
    url: https://12factor.net/
    kind: guide
    note: "Config, backing services, disposability and logs: the ideas behind this brief."
  - title: "awesome-compose"
    url: https://github.com/docker/awesome-compose
    kind: guide
    note: "Docker's sample stacks with proxies, APIs and databases, to compare with yours."
  - title: "Redis serialization protocol specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
    kind: spec
    note: "The wire format the API speaks to Redis with nothing but a socket."
  - title: "Networking in Compose"
    url: https://docs.docker.com/compose/how-tos/networking/
    kind: docs
    note: "Service names as host names, and custom networks per service."
  - title: "NGINX reverse proxy"
    url: https://docs.nginx.com/nginx/admin-guide/web-server/reverse-proxy/
    kind: guide
    note: "proxy_pass, passing headers and buffering, from the NGINX admin guide."
---

## The brief

Eleven modules taught one idea at a time. The capstone puts them together on one small but complete application, the way you would at work: start from what is asked, decide, build, harden, release, and keep it running. Every step is checked in your sandbox, and every lesson starts with a button that restores the previous lesson's result, so you can also jump in anywhere.

Here is the brief:

> The team wants a hit counter behind its status page.
>
> 1. There is **one** public entrypoint, a reverse proxy on port **8100**. Nothing else is reachable from outside.
> 2. An API counts visits in Redis. The count survives restarts, redeploys and reboots.
> 3. Only the API can talk to Redis, and Redis has no way out to the internet.
> 4. The API receives an access token as a **secret file**: never in an environment variable, never in an image.
> 5. Nothing runs as root unless it must. Every container is read-only, has only the capabilities it needs, and has resource limits.
> 6. The stack starts in the right order and reports itself healthy, or fails loudly.
> 7. Releases go to the registry at `localhost:5000` and are deployed **by digest**, so a rollback is a one-line change.
> 8. Whoever is on call can back up the data and roll back a bad release.

Each line maps to something you already know:

| Requirement | Docker decision | Module |
| --- | --- | --- |
| 1 | only `web` gets `ports:`, everything else talks over networks | 2, 7 |
| 2 | a named volume for Redis, append-only persistence | 6 |
| 3 | two networks, the back one `internal: true` | 7 |
| 4 | a Compose secret, mounted at `/run/secrets/api_token` | 8, 10 |
| 5 | non-root users, `read_only`, `cap_drop`, limits | 10, 11 |
| 6 | healthchecks, `depends_on` conditions, `up --wait` | 8, 11 |
| 7 | tags, push, digests | 3, 11 |
| 8 | volume backups, logs, rollbacks | 6, 9, 11 |

## The plan

Decide the shape before writing YAML. Three services:

```diagram capstone-arch
```

| Service | Image | Networks | Published | Storage | Secret | Health |
| --- | --- | --- | --- | --- | --- | --- |
| `web` | `nginx:alpine` | front | `8100:80` | config file, read-only bind mount | none | the process |
| `api` | `capstone/api`, built here | front, back | none | none | `api_token` | `GET /healthz` |
| `cache` | `redis:alpine` | back | none | volume `cache-data` | none | `redis-cli ping` |

The two networks are the security design. `web` and `api` share `front`; `api` and `cache` share `back`. A container can only reach names on its own networks, so `web` cannot even look up `cache`: if the proxy is ever compromised, the database is not one hop away.

That is a claim worth checking on the finished stack rather than taking on trust:

```console runnable
$ docker compose ps --format '{{.Service}} {{.Networks}}'
api capstone_front,capstone_back
cache capstone_back
web capstone_front
$ docker compose exec api python3 -c 'import socket; print(socket.gethostbyname("cache"))'
172.20.0.2
$ docker compose exec web getent hosts cache
$ echo $?
2
$ docker compose exec web getent hosts api
172.18.0.2        api  api
```

From `api` the name resolves; from `web` it does not resolve at all — nothing printed, exit 2, which is `getent` for "no such host". There is no address to connect to, so there is nothing for a firewall rule to allow or deny later. The daemon's own view of the two networks says the same thing from the other side:

```console runnable
$ docker network inspect capstone_back -f '{{range .Containers}}{{.Name}} {{end}}'
capstone-cache-1 capstone-api-1
$ docker network inspect capstone_front -f '{{range .Containers}}{{.Name}} {{end}}'
capstone-web-1 capstone-api-1
```

Making `back` internal removes its route to the outside world as well, which is visible as an absence in the routing table:

```console runnable
$ docker network inspect capstone_back -f 'internal={{.Internal}}'
internal=true
$ docker compose exec cache ip route
172.20.0.0/16 dev eth0 scope link  src 172.20.0.2
$ docker compose exec api ip route
default via 172.18.0.1 dev eth1
172.18.0.0/16 dev eth1 scope link  src 172.18.0.2
172.20.0.0/16 dev eth0 scope link  src 172.20.0.3
```

`cache` has one route, to its own subnet, and no `default` line: nothing to send a packet to an address off that network. `api` has a default route, on `eth1`, the `front` interface — so `api` reaches the internet and `cache` cannot, without a single firewall rule being written.

```quiz
id: why-two-networks
question: Why does the plan put `cache` on a separate network that `web` is not on?
options:
  - Redis needs its own subnet to run
  - text: So the proxy, the only exposed service, has no network path to the database
    correct: true
  - Compose requires one network per image
  - To make Redis faster
explain: Networks are the firewall between services. `api` joins both because it is the only one that needs both.
```

## The layout

```text
/home/learner/lab/m12
├── compose.yaml          Lesson 3
├── api/                  the build context: only what the image needs
│   ├── app.py
│   ├── Dockerfile        Lesson 2
│   └── .dockerignore
├── proxy/
│   └── default.conf      mounted read-only into web
└── secrets/
    └── api_token.txt     outside api/, so never in a build context
```

The build context is `api/`, not the project root. Whatever sits in `secrets/` can never be sent to the builder, copied by a careless `COPY . .`, or baked into a layer. Three files are all a build of `api/` is offered:

```console runnable
$ docker build -f /tmp/ctx.Dockerfile --no-cache --progress=plain -t ctxprobe api
#7 [3/3] RUN find /ctx -type f | sort
#7 0.141 /ctx/.dockerignore
#7 0.141 /ctx/Dockerfile
#7 0.141 /ctx/app.py
$ docker run --rm ctxprobe ls /ctx/../secrets
ls: /ctx/../secrets: No such file or directory
```

That Dockerfile was `COPY . /ctx` followed by `RUN find /ctx -type f`, which is as greedy as a Dockerfile gets. The context is a boundary, not a filter: there is no `..` out of it, so the token is not hidden from the build, it is absent from it. `.dockerignore` is a second layer for things that *are* in the context and should not be sent, such as `__pycache__`; it is not what protects the token.

## The API

The API is deliberately small and uses only Python's standard library, so the image needs nothing but Python:

```python
import json
import os
import signal
import socket
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

CACHE = (os.environ.get("REDIS_HOST", "cache"), 6379)
TOKEN_FILE = "/run/secrets/api_token"


def incr(key):
    with socket.create_connection(CACHE, timeout=2) as s:
        s.sendall(f"*2\r\n$4\r\nINCR\r\n${len(key)}\r\n{key}\r\n".encode())
        return int(s.recv(64).decode()[1:])


def secret_loaded():
    try:
        with open(TOKEN_FILE) as f:
            return bool(f.read().strip())
    except OSError:
        return False


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            code, body = 200, {"status": "ok", "secret_loaded": secret_loaded()}
        elif self.path == "/hits":
            try:
                code, body = 200, {"hits": incr("hits")}
            except OSError as e:
                code, body = 503, {"error": f"cache unavailable: {e}"}
        else:
            code, body = 404, {"error": "not found"}
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def stop(signum, frame):
    print("SIGTERM received, shutting down", flush=True)
    sys.exit(0)


signal.signal(signal.SIGTERM, stop)
print("api listening on :8000", flush=True)
HTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
```

- `GET /hits` sends Redis an `INCR hits` command in Redis's wire format and returns the new count. If Redis is down it answers `503` instead of crashing.
- `GET /healthz` says the process works and whether the token file is readable. It does **not** check Redis: if it did, a Redis restart would mark the API unhealthy too, and anything acting on health would restart the wrong thing.
- The `SIGTERM` handler makes `docker stop` finish in milliseconds ([[production]]).
- The Redis host comes from `REDIS_HOST`, defaulting to the service name `cache`.

Stop `cache` on the finished stack and all of that is one screen:

```console runnable
$ docker compose stop cache
$ docker compose ps --format '{{.Service}} {{.Status}}'
api Up 14 seconds (healthy)
web Up 2 minutes
$ curl -s -w ' HTTP %{http_code}\n' localhost:8100/hits
{"error": "cache unavailable: [Errno -5] Name has no usable address"} HTTP 503
```

The API did not crash, did not retry forever, and did not go unhealthy: it reported the dependency's state in the response that needed it, with a status code a proxy and a monitor both understand. `Name has no usable address` is the error worth recognising — with `cache` stopped there is no container on `capstone_back` for the embedded DNS to answer with, so the failure arrives as a name lookup rather than a refused connection.

The `SIGTERM` handler is worth timing, because the alternative is not subtle:

```console runnable
$ docker compose exec api sh -c 'cat /proc/1/comm'
python
$ docker compose stop api
docker compose stop api: 0.23s
$ docker inspect -f '{{.State.ExitCode}}' capstone-api-1
0
$ docker compose logs api --tail 1
api-1  | SIGTERM received, shutting down
```

Against a container whose process ignores the signal:

```console runnable
$ docker run -d --name deaf alpine:3.22 sh -c 'trap "" TERM; while true; do sleep 1; done'
$ docker stop deaf
docker stop deaf: 10.18s
$ docker inspect -f '{{.State.ExitCode}}' deaf
137
```

Ten seconds and exit 137 — the default grace period elapsed and `SIGKILL` finished the job. `0.23s` and exit `0` is what a handler buys, and it only works because `app.py` is PID 1: `/proc/1/comm` says `python`, not `sh`, so the signal reaches the program rather than a shell that will not pass it on.
```quiz
id: healthz-scope
question: Why does `/healthz` ignore whether Redis is reachable?
options:
  - Python cannot check Redis in a healthcheck
  - text: The API's health should describe the API; a Redis outage would otherwise make a healthy API look broken
    correct: true
  - Healthchecks must never open network connections
  - Redis has no way to report health
explain: "Keep health about the container itself. The /hits endpoint already reports a Redis outage as a 503."
```

## The proxy

`proxy/default.conf` replaces the default site of `nginx:alpine`:

```nginx
server {
    listen 80;

    location / {
        proxy_pass http://api:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
```

`api` is the Compose service name, resolved by Docker's embedded DNS on the `front` network. nginx resolves `proxy_pass` host names **once, while it reads the configuration**, and treats a name it cannot resolve as a fatal configuration error rather than something to retry. Run this file with nothing called `api` around and nginx does not start at all:

```console runnable
$ docker run --rm -v /home/learner/lab/m12/proxy/default.conf:/etc/nginx/conf.d/default.conf:ro nginx:alpine
/docker-entrypoint.sh: Configuration complete; ready for start up
2026/10/06 01:40:55 [emerg] 1#1: host not found in upstream "api" in /etc/nginx/conf.d/default.conf:5
nginx: [emerg] host not found in upstream "api" in /etc/nginx/conf.d/default.conf:5
```

`[emerg]` is nginx's fatal level, and line 5 is the `proxy_pass`. This is why the configuration cannot be checked on its own: `nginx -t` has to resolve the name too, so a syntax check needs something answering to `api`, even a fake one:

```console runnable
$ docker run --rm --add-host api:127.0.0.1 -v /home/learner/lab/m12/proxy/default.conf:/etc/nginx/conf.d/default.conf:ro nginx:alpine nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

In the real stack, startup order (Lesson 3) is what guarantees `api` is resolvable by the time `web` reads this file.

## The token

```sh runnable
cd /home/learner/lab/m12
head -c 30 /dev/urandom | base64 > secrets/api_token.txt
sudo chown 10001 secrets/api_token.txt
sudo chmod 400 secrets/api_token.txt
```

Thirty random bytes make a 40-character token, and the file is 41 bytes with its newline:

```console runnable
$ sudo cat secrets/api_token.txt | tr -d '\n' | wc -c
40
$ stat -c '%i %u %g %a' secrets/api_token.txt
46427 10001 1000 400
```

The ownership matters more than it looks. Compose delivers a secret that comes from a `file:` as a **bind mount** of that file, so the container sees the host's own owner and mode — and the `uid`, `gid` and `mode` options of the long secret syntax are **ignored** for file secrets. Ask for all three and watch them have no effect:

```yaml
services:
  probe:
    image: alpine:3.22
    command: sh -c 'stat -c "%i %u %g %a" /run/secrets/api_token'
    secrets:
      - source: api_token
        target: api_token
        uid: "999"      # ignored for a file secret
        gid: "999"      # ignored
        mode: 0444      # ignored
secrets:
  api_token:
    file: ./secrets/api_token.txt
```

```console runnable
$ docker compose run --rm probe
46427 10001 1000 400
```

The same inode, the same owner, the same mode as on the host: one file, mounted, not a copy Docker made and could have re-owned. The documentation is explicit that this is silent — a bind mount cannot remap a UID, so Compose drops the request without a word.

Those three options are not useless, though. They work when the secret's source is `environment:`, because then Compose writes the value into a file of its own making and can own it as asked. The same service, the same options, one line of top-level YAML changed:

```yaml
secrets:
  api_token:
    environment: TOKEN
```

```console runnable
$ TOKEN=$(sudo cat secrets/api_token.txt) docker compose run --rm probe
60625 999 999 444
```

A different inode — a new file — owned `999:999` with mode `444`, exactly as asked. That is the tell for which kind of secret you have. This capstone keeps `file:`, because requirement 4 says the token must never pass through an environment variable, and `environment:` would put it in the shell that runs Compose. So the host's `chown` and `chmod` are the only things that decide who can read it.

So the API will run as user `10001` (Lesson 2), and the token has to be readable by that UID on the host. A token left owned by root with mode `600` is present at `/run/secrets/api_token` and unreadable to the API. Worth doing once, because of how little there is to see:

```console runnable
$ sudo chown 0:0 secrets/api_token.txt && sudo chmod 600 secrets/api_token.txt
$ ls -l secrets/api_token.txt
-rw------- 1 root root 41 Oct  8 12:29 secrets/api_token.txt
$ docker compose up -d --force-recreate api
$ docker inspect -f '{{.State.Health.Status}}' capstone-api-1
healthy
$ curl -s localhost:8100/healthz
{"status": "ok", "secret_loaded": false}
$ docker compose exec api sh -c 'ls -l /run/secrets/api_token; cat /run/secrets/api_token'
-rw-------    1 root     root            41 Oct  8 12:29 /run/secrets/api_token
cat: can't open '/run/secrets/api_token': Permission denied
```

`-rw------- root root` is what a careful person's `ls` looks like, and the container is **healthy**: Docker is checking that the process answers, which it does. The file is there, the right size, the right mode, and the API cannot open it. The only thing anywhere that says so is the `secret_loaded: false` the application chose to report — which is the argument for a health endpoint that names its own preconditions rather than returning a bare `ok`.

Owned by `10001` with mode `400`, only the API's user and root can read it, and the same request answers `"secret_loaded": true`.

```command
id: chown-token
question: In `~/lab/m12`, make user ID `10001` the owner of `secrets/api_token.txt`.
accept:
  - sudo chown 10001 secrets/api_token.txt
  - chown 10001 secrets/api_token.txt
  - chown 10001:10001 secrets/api_token.txt
  - chown 10001 ./secrets/api_token.txt
pattern: '^(sudo )?chown 10001(:10001)? (\./)?secrets/api_token\.txt$'
```

```quiz
id: secret-outside-context
question: What does keeping `secrets/` outside `api/` guarantee?
options:
  - The token is encrypted on disk
  - text: The token is never part of the API's build context, so no Dockerfile instruction can copy it into an image
    correct: true
  - Compose refuses to mount files from inside a build context
  - The token is deleted after the build
explain: A .dockerignore would also work, but a file that is not in the context at all cannot leak by mistake.
```

```quiz
id: secret-mode-ignored
question: "A Compose secret declared as `file: ./secrets/api_token.txt` is granted with `uid: \"999\"` and `mode: 0444`. Inside the container, `/run/secrets/api_token` is owned by `10001` with mode `400`. Why?"
options:
  - "Compose applies the options only after the container's first restart"
  - text: "A `file:` secret is bind-mounted, which cannot remap a UID, so the options are silently ignored and the host's owner and mode are what the container sees"
    correct: true
  - "`mode: 0444` is invalid octal and was rejected"
  - "The options apply only to the `target` path, not the file"
explain: "The same inode appears on both sides, so there is one file, not a copy. The options do work when the source is `environment:`, where Compose creates the file itself. With `file:`, `chown` and `chmod` on the host are the only controls."
```

```mistakes
- **Publishing every service** "to be able to test it". Only the entrypoint gets `ports:`; test the rest from inside the network.
- **One flat network**, so the proxy can reach the database directly.
- **Tokens in `environment:`**, where `docker inspect` and every child process can read them.
- **Secrets inside the build context**, one `COPY . .` away from an image layer.
- **A secret file the container user cannot read**, which looks fine on the host, leaves the container `healthy`, and
  fails only as whatever the application chooses to report.
```

## Practice

```task
id: scaffold
title: Scaffold the project
goal: |
  The button below writes `api/app.py` from this lesson into `~/lab/m12`. Create the rest of the scaffold there:

  - `api/.dockerignore` that excludes `__pycache__`, `*.pyc` and `.env`
  - `proxy/default.conf` that proxies every request to `http://api:8000`
  - `secrets/api_token.txt` with a random token of at least 32 characters, owned by user ID `10001` and readable only by its owner
setup: |
  @include shared/app.sh
checks:
  - name: The layout is there
    run: cd /home/learner/lab/m12 && ls api/app.py api/.dockerignore proxy/default.conf secrets/api_token.txt >/dev/null && echo scaffolded
    expect: scaffolded
  - name: .dockerignore excludes caches, bytecode and .env
    run: f=/home/learner/lab/m12/api/.dockerignore; grep -Eq '(^|/)__pycache__/?$' $f && grep -Eq '(^|/)\*\.pyc$' $f && grep -Eq '(^|/)\.env$' $f && echo ignored
    expect: ignored
  - name: The proxy configuration is valid and points at api:8000
    run: cd /home/learner/lab/m12 && c=$(grep -cE 'proxy_pass +http://api:8000/?;' proxy/default.conf 2>/dev/null); echo "${c:-0}"; docker run --rm --add-host api:127.0.0.1 -v /home/learner/lab/m12/proxy:/etc/nginx/conf.d:ro nginx:alpine nginx -t 2>&1 | grep -c 'syntax is ok'
    expect: |-
      1
      1
  - name: The token is long enough and only user 10001 can read it
    run: f=/home/learner/lab/m12/secrets/api_token.txt; [ "$(sudo cat $f | tr -d '\n' | wc -c)" -ge 32 ] && echo long; stat -c '%u %a' $f
    match: '^long\n10001 [46]00$'
solution: |
  mkdir -p /home/learner/lab/m12/api /home/learner/lab/m12/proxy /home/learner/lab/m12/secrets && cd /home/learner/lab/m12
  printf '__pycache__\n*.pyc\n.env\n' > api/.dockerignore
  cat > proxy/default.conf <<'EOF'
  server {
      listen 80;

      location / {
          proxy_pass http://api:8000;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      }
  }
  EOF
  head -c 30 /dev/urandom | base64 > secrets/api_token.txt
  sudo chown 10001 secrets/api_token.txt
  sudo chmod 400 secrets/api_token.txt
  cd /home/learner
```
