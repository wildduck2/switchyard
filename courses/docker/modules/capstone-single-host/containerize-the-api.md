---
id: containerize-the-api
title: Containerize the API
summary: Write the API's Dockerfile the way [[writing-dockerfiles]], [[security]] and [[production]] taught. A small base, a numeric non-root user, code the app cannot change, an exec-form command that handles SIGTERM, and a healthcheck that needs no extra tools. Then lint it, build it, and prove each of those properties on the image alone, before any Compose file exists.
minutes: 26
objectives:
  - Write a Dockerfile that passes `docker build --check` without warnings
  - Run the API as a numeric non-root user that cannot modify its own code
  - Write a healthcheck with the application's own runtime and a fast start interval
  - Prove an image's properties by inspecting it and running it on its own
sources:
  - title: Building best practices
    url: https://docs.docker.com/build/building/best-practices/
  - title: "Dockerfile reference: HEALTHCHECK"
    url: https://docs.docker.com/reference/dockerfile/#healthcheck
  - title: Build checks
    url: https://docs.docker.com/build/checks/
resources:
  - title: "Python language-specific guide"
    url: https://docs.docker.com/guides/python/
    kind: guide
    note: "Docker's Python guide, from Dockerfile to Compose, with a non-root user."
  - title: "Dockerfile reference: USER"
    url: https://docs.docker.com/reference/dockerfile/#user
    kind: reference
    note: "Names versus numeric IDs, and what happens when the user does not exist."
  - title: "Pod Security Standards"
    url: https://kubernetes.io/docs/concepts/security/pod-security-standards/
    kind: docs
    note: "The Restricted profile requires runAsNonRoot, which the kubelet can only verify for a numeric USER."
  - title: "Python command line: PYTHONUNBUFFERED"
    url: https://docs.python.org/3/using/cmdline.html#envvar-PYTHONUNBUFFERED
    kind: reference
    note: "Why Python output can lag behind in docker logs without it."
  - title: "http.server"
    url: https://docs.python.org/3/library/http.server.html
    kind: reference
    note: "The standard library server the API uses, and why production apps use a real one."
---

## The Dockerfile

`api/Dockerfile`:

```dockerfile
FROM python:3.12-alpine
LABEL org.opencontainers.image.title="capstone-api" \
      org.opencontainers.image.version="1.0.0"
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
RUN adduser -D -H -u 10001 app
WORKDIR /app
COPY app.py .
USER 10001
EXPOSE 8000
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=1s \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"]
CMD ["python", "app.py"]
```

Every line is a decision from an earlier module:

| Line | Why |
| --- | --- |
| `FROM python:3.12-alpine` | Python and nothing else, pinned to a minor version ([[images-and-registries]] and [[production]]) |
| `LABEL org.opencontainers.image.*` | says what the image is and which version, for anyone inspecting it later ([[production]]) |
| `PYTHONDONTWRITEBYTECODE=1` | Python will not try to write `__pycache__` next to the code, which a read-only filesystem would refuse anyway (Lesson 4) |
| `PYTHONUNBUFFERED=1` | output reaches `docker logs` at once instead of sitting in a buffer ([[debugging]]) |
| `adduser -D -H -u 10001 app` | a user with a fixed ID, no password and no home directory ([[security]]) |
| `COPY app.py .` | only the application; the files stay owned by root, so the app can read its code but not change it |
| `USER 10001` | numeric, so any runtime can verify "not root" without looking up a name |
| `EXPOSE 8000` | documents the port; it publishes nothing ([[networking]]) |
| `HEALTHCHECK ...` | checks the API with its own runtime, in exec form, probing every second while it starts ([[production]]) |
| `CMD ["python", "app.py"]` | exec form: Python is PID 1 and its `SIGTERM` handler runs on `docker stop` ([[production]]) |

A few of these deserve a second look.

**The user and the code.** It is tempting to write `COPY --chown=app:app` or `chown -R app /app`. Don't: an application that can rewrite its own code gives an attacker who finds a bug a way to persist. Read-only for the app is the right default; give it a writable directory only for what it really writes.

**Numeric `USER`.** `USER app` works, but `app` means nothing until something reads `/etc/passwd` inside the image. `USER 10001` can be checked from the outside: Kubernetes' `runAsNonRoot`, for example, refuses to start a container whose user it cannot prove is not root.

**The healthcheck.** `urlopen` raises an exception on a refused connection, a timeout or an HTTP error, so `python -c` exits with 1 exactly when the API is unhealthy, and needs no `curl` in the image. `--start-interval=1s` probes every second during the 10-second start period. Build the same image with and without that one flag and time how long each takes to report `healthy`:

```console
with --start-interval=1s   healthy after  1.3s
without it                 healthy after  5.3s
```

Five seconds, not ten: with no `--start-interval` the daemon falls back to its own default of 5s during the start period, so dropping the flag costs about four seconds here rather than the full `--interval`. It is still four seconds on every start, and it is what `docker compose up --wait` waits for.

```quiz
id: numeric-user
question: Why use `USER 10001` rather than `USER app`?
options:
  - Names are not allowed in USER
  - text: A numeric ID can be verified as non-root without reading the image's /etc/passwd
    correct: true
  - Numeric users get fewer capabilities
  - It makes the image smaller
explain: Both run the same process. Only the numeric form tells a platform, before starting anything, that the user is not root.
```

```quiz
id: code-ownership
question: The Dockerfile copies `app.py` without `--chown`. What does that achieve?
options:
  - Nothing; ownership inside images is ignored
  - text: The file stays owned by root, so the API's user can read it but cannot modify it
    correct: true
  - The API's user cannot read the file
  - The file is deleted after the build
explain: Files are world-readable by default, so user 10001 reads the code; only root could change it.
```

A note on `http.server`: it is ideal for a capstone because it needs nothing installed, but Python's documentation recommends against it for production. Real services run a proper server such as Gunicorn or Uvicorn; the Dockerfile keeps exactly the same shape.

## Lint and build

```console runnable
$ cd /home/learner/lab/m12/api
$ docker build --check .
Check complete, no warnings found.
$ docker build -t capstone/api:1.0.0 .
...
#9 exporting attestation manifest sha256:83c5b415b925… done
#9 exporting manifest list sha256:b4911dc19cb7… done
#9 naming to docker.io/capstone/api:1.0.0 done
#9 unpacking to docker.io/capstone/api:1.0.0 0.0s done
#9 DONE 0.1s
$ docker image ls capstone/api --format '{{.Repository}}:{{.Tag}}  {{.Size}}'
capstone/api:1.0.0  87.9MB
$ docker image inspect -f '{{len .RootFS.Layers}} layers' capstone/api:1.0.0
7 layers
```

The build context is `api/`: `app.py`, the Dockerfile and `.dockerignore`. The token in `../secrets` is not part of it.

Two details in that output are worth noticing. `docker.io/capstone/api:1.0.0` is just how the daemon spells a name with no registry - nothing was pushed anywhere. And a plain local build exports an **attestation manifest** and a **manifest list**, not a single image manifest, because the default builder records provenance; [[supply-chain-security]] reads what is in it.

## Prove it before composing

A property you have not seen is a property you do not have. Most of them can be read off the image before anything runs, which is also how a registry or an admission controller would see it:

```console runnable
$ docker image inspect capstone/api:1.0.0 --format '{{"User:        "}}{{.Config.User}}
{{"WorkingDir:  "}}{{.Config.WorkingDir}}
{{"Cmd:         "}}{{json .Config.Cmd}}
{{"Entrypoint:  "}}{{json .Config.Entrypoint}}
{{"Exposed:     "}}{{json .Config.ExposedPorts}}
{{"Labels:      "}}{{json .Config.Labels}}
{{"StopSignal:  "}}{{.Config.StopSignal}}'
User:        10001
WorkingDir:  /app
Cmd:         ["python","app.py"]
Entrypoint:  null
Exposed:     {"8000/tcp":{}}
Labels:      {"org.opencontainers.image.title":"capstone-api","org.opencontainers.image.version":"1.0.0"}
StopSignal:
```

`StopSignal` is **empty**, which is not a mistake: the Dockerfile never set one, and `SIGTERM` is the daemon's default rather than something stored in the image. Set `STOPSIGNAL` only when an application wants a different one.

The healthcheck comes out as the daemon stores it:

```console runnable
$ docker image inspect -f '{{json .Config.Healthcheck}}' capstone/api:1.0.0 | jq .
{
  "Test": [
    "CMD",
    "python",
    "-c",
    "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"
  ],
  "Interval": 10000000000,
  "Timeout": 3000000000,
  "StartPeriod": 10000000000,
  "StartInterval": 1000000000
}
$ docker image inspect -f '{{.Config.Healthcheck.StartInterval}}' capstone/api:1.0.0
1s
```

`Test[0]` is `CMD` for the exec form and `CMD-SHELL` for the shell form, which is how a check can tell them apart. The durations are nanoseconds in JSON and a Go duration through `--format`, so the same field reads `1000000000` or `1s` depending on how you ask - worth knowing before writing a comparison against either.

The numeric user is the one property a machine can judge from here:

```console runnable
$ docker image inspect -f '{{.Config.User}}' capstone/api:1.0.0 | grep -Eq '^[1-9][0-9]*(:[0-9]+)?$' && echo non-root
non-root
$ docker image inspect -f '{{.Config.User}}' capstone/api:named
app
$ docker run --rm --entrypoint id capstone/api:named
uid=10001(app) gid=10001(app) groups=10001(app)
```

The second image is the same Dockerfile with `USER app`. Inside, the two are identical - the same uid, the same groups - but from the outside one says `10001` and the other says `app`, and nothing outside the image can turn `app` into a number without opening it.

Then run it and check what only running can show:

```console runnable
$ docker run -d --name api-solo -p 8000:8000 capstone/api:1.0.0
$ docker inspect -f '{{.State.Health.Status}}' api-solo
healthy
$ curl -s localhost:8000/healthz
{"status": "ok", "secret_loaded": false}
$ curl -s localhost:8000/hits
{"error": "cache unavailable: [Errno -2] Name does not resolve"}
$ docker exec api-solo id
uid=10001(app) gid=10001(app) groups=10001(app)
$ docker exec api-solo touch /app/app.py
touch: /app/app.py: Permission denied
$ time docker stop api-solo
api-solo

real    0m0.172s
$ docker inspect -f '{{.State.ExitCode}}' api-solo
0
$ docker logs api-solo | tail -1
SIGTERM received, shutting down
```

Healthy within two seconds, no secret yet (Compose provides it), a clean `503` without Redis, non-root, unable to change its code, and stopped in under a second with exit code 0. Clean up with `docker rm api-solo`.

Three of those deserve the detail:

```console runnable
$ docker inspect -f '{{json .State.Health}}' api-solo | jq -c '{Status, FailingStreak, log: (.Log|length), firstExit: .Log[0].ExitCode, firstOut: .Log[0].Output}'
{"Status":"healthy","FailingStreak":0,"log":1,"firstExit":0,"firstOut":""}
$ docker exec api-solo ls -l /app
total 4
-rw-r--r--    1 root     root          1508 Oct  8 13:30 app.py
$ docker exec api-solo ls -a /app
. .. app.py
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8000/hits
503
$ curl -s localhost:8000/nope
{"error": "not found"}
$ docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}} [{{.State.Error}}]' api-solo
0 false []
```

One health entry, no failures, exit 0 and no output - `urlopen` prints nothing when it succeeds, so a healthy check has an empty `Output` and that is not a sign the probe did not run. `app.py` is `root root` with mode `644`: readable by everyone, writable by root alone, which is what makes the `touch` fail. And `/app` holds only `app.py` - `.dockerignore` is not copied into an image, and nothing from `../secrets` could be, since the context is `api/`.

```command
id: health-status-cmd
question: Print only the health status of the container `api-solo`.
accept:
  - docker inspect -f '{{.State.Health.Status}}' api-solo
  - docker inspect --format '{{.State.Health.Status}}' api-solo
  - docker container inspect -f '{{.State.Health.Status}}' api-solo
  - docker inspect -f "{{.State.Health.Status}}" api-solo
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.State\.Health\.Status ?\}\}(''|") api-solo$'
```

## What the checks catch, and what they do not

Write the same API the easy way - `chown -R`, a named user, `curl` for the healthcheck, a shell-form command - and `docker build --check` has exactly one thing to say:

```console runnable
$ docker build --check -f Dockerfile.bad .
Check complete, 1 warning has been found!

WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
Dockerfile.bad:9
--------------------
   7 |     EXPOSE 8000
   8 |     HEALTHCHECK --interval=10s CMD curl -f http://127.0.0.1:8000/healthz || exit 1
   9 | >>> CMD python app.py
--------------------
```

One warning, for the `CMD`. The checks say nothing about `chown -R app /app`, nothing about `USER app`, and nothing about a healthcheck that calls a program the image does not contain - those are not Dockerfile mistakes it can see. They show up when it runs:

```console runnable
$ docker inspect -f '{{.State.Health.Status}}' api-bad
starting
$ docker inspect -f '{{(index .State.Health.Log 0).Output}}' api-bad
/bin/sh: curl: not found
$ docker exec api-bad touch /app/app.py; echo "exit=$?"
exit=0
```

Stuck at `starting` forever, because a probe that cannot run never passes and the container never turns `unhealthy` during its start period either; `Log[0].Output` names the reason in four words. And the application can rewrite its own code.

The `CMD` warning is the subtle one, and on this image it costs nothing at all. Three forms of the same command, each run and then stopped:

```console
FORM       PID 1 INSIDE                               RESULT
exec       python app.py                               0.1s, exit 0   handler ran
shell      python app.py                               0.1s, exit 0   handler ran
shelland   /bin/sh -c python app.py && echo never     10.2s, exit 137 handler did NOT run
```

`CMD python app.py` behaves **exactly** like the exec form here: busybox `sh -c` with a single command replaces itself with that command, so Python is still PID 1 and still gets the signal. Add anything the shell has to stay around for - `&&`, a pipe, a redirect, a second command - and the shell remains PID 1, Python never sees `SIGTERM`, `docker stop` waits the full ten seconds and kills it: exit `137` is `128 + 9`, SIGKILL.

`--check` warns on both shell forms, because it cannot know which shell the image has or what the command will grow into next. That is the right call: the exec form is one pair of brackets, and it is the difference between a 0.1-second stop and a 10-second one.

```mistakes
- **`chown -R app /app`**, giving the application write access to its own code.
- **`USER app`** in images that must be verifiably non-root.
- **Installing `curl` just for the healthcheck** when the runtime can do it.
- **Shell-form `CMD`**, which `docker build --check` flags; harmless for a single command on busybox, 10 seconds and exit 137 as soon as the shell has a reason to stay.
- **A healthcheck that tests dependencies**, so one database hiccup marks every service unhealthy.
```

## Practice

```task
id: api-image
title: Build the API image
goal: |
  The button below restores the scaffold from Lesson 1 in `~/lab/m12`. Write `api/Dockerfile` so that the image:

  - passes `docker build --check` without warnings
  - runs as a numeric, non-root user
  - has a healthcheck that requests `/healthz` and turns healthy within a few seconds
  - uses an exec-form command, so `docker stop` ends it quickly with exit code 0

  Build it as `capstone/api:1.0.0`.
setup: |
  @include shared/files.sh
  rm -f /home/learner/lab/m12/api/Dockerfile
  docker image rm -f capstone/api:1.0.0 >/dev/null 2>&1; true
checks:
  - name: The Dockerfile passes the build checks
    run: cd /home/learner/lab/m12/api && docker build --check . >/dev/null 2>&1 && echo lint-clean
    expect: lint-clean
  - name: The image runs as a numeric non-root user and has a healthcheck
    run: docker image inspect -f '{{.Config.User}}' capstone/api:1.0.0 | grep -Eq '^[1-9][0-9]*(:[0-9]+)?$' && echo non-root; docker image inspect -f '{{if .Config.Healthcheck}}{{index .Config.Healthcheck.Test 0}}{{end}}' capstone/api:1.0.0
    match: '^non-root\nCMD(-SHELL)?$'
  - name: It turns healthy on its own, then stops cleanly within 5 seconds
    run: 'docker rm -f api-check >/dev/null 2>&1; docker run -d --name api-check capstone/api:1.0.0 >/dev/null; for i in $(seq 20); do [ "$(docker inspect -f "{{.State.Health.Status}}" api-check)" = healthy ] && break; sleep 1; done; docker inspect -f "{{.State.Health.Status}}" api-check; s=$(date +%s); docker stop api-check >/dev/null; echo "$(docker inspect -f "{{.State.ExitCode}}" api-check) $(( $(date +%s) - s < 5 ))"; docker rm api-check >/dev/null'
    expect: |-
      healthy
      0 1
solution: |
  cd /home/learner/lab/m12/api
  cat > Dockerfile <<'EOF'
  FROM python:3.12-alpine
  LABEL org.opencontainers.image.title="capstone-api" \
        org.opencontainers.image.version="1.0.0"
  ENV PYTHONDONTWRITEBYTECODE=1 \
      PYTHONUNBUFFERED=1
  RUN adduser -D -H -u 10001 app
  WORKDIR /app
  COPY app.py .
  USER 10001
  EXPOSE 8000
  HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=1s \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"]
  CMD ["python", "app.py"]
  EOF
  docker build -t capstone/api:1.0.0 .
  cd /home/learner
```

```exercise
id: review
title: Review a colleague's Dockerfile
prompt: |
  A colleague containerized a small file server in `~/lab/m12/review`. It works, but anyone can download `http://host:8080/.env`, which holds a token, and the token is also baked into the image. Fix the Dockerfile so that:

  - only `app.py` ends up in the image, and the token appears nowhere in it
  - the server runs as a numeric non-root user
  - a healthcheck requests `http://127.0.0.1:8080/` with Python and turns healthy within a few seconds
  - `docker build --check` reports no warnings, and `docker stop` ends it quickly with exit code 0

  The checker builds the image and runs it.
file: /home/learner/lab/m12/review/Dockerfile
lang: dockerfile
starter: |
  FROM python:3.12-alpine
  WORKDIR /app
  COPY . .
  ENV API_TOKEN=dev-token-123
  EXPOSE 8080
  CMD python app.py
lint:
  - name: No token in the Dockerfile
    not: 'API_TOKEN|dev-token'
  - name: Has a healthcheck
    match: '^HEALTHCHECK '
  - name: Uses an exec-form command
    match: '^CMD \['
before: |
  mkdir -p /home/learner/lab/m12/review && cd /home/learner/lab/m12/review
  printf 'import signal\nimport sys\nfrom http.server import HTTPServer, SimpleHTTPRequestHandler\n\nsignal.signal(signal.SIGTERM, lambda *_: sys.exit(0))\nHTTPServer(("0.0.0.0", 8080), SimpleHTTPRequestHandler).serve_forever()\n' > app.py
  printf 'API_TOKEN=dev-token-123\n' > .env
  printf '# notes\nrotate the token before the release\n' > notes.md
  docker rm -f review-check >/dev/null 2>&1
  docker image rm -f review:check >/dev/null 2>&1; true
checks:
  - name: It builds without warnings
    run: cd /home/learner/lab/m12/review && docker build --check . >/dev/null 2>&1 && docker build -q -t review:check . >/dev/null && echo clean
    expect: clean
  - name: Only app.py is copied, and the token is nowhere in the image
    run: docker run --rm --entrypoint sh review:check -c 'find / -xdev \( -name .env -o -name notes.md \) 2>/dev/null | wc -l'; docker image inspect -f '{{json .Config.Env}}' review:check | grep -c dev-token
    expect: |-
      0
      0
  - name: It runs as a numeric non-root user
    run: docker image inspect -f '{{.Config.User}}' review:check
    match: '^[1-9][0-9]*(:[0-9]+)?$'
  - name: It turns healthy, then stops cleanly within 5 seconds
    run: 'docker run -d --name review-check review:check >/dev/null; for i in $(seq 20); do [ "$(docker inspect -f "{{.State.Health.Status}}" review-check)" = healthy ] && break; sleep 1; done; docker inspect -f "{{.State.Health.Status}}" review-check; s=$(date +%s); docker stop review-check >/dev/null; echo "$(docker inspect -f "{{.State.ExitCode}}" review-check) $(( $(date +%s) - s < 5 ))"; docker rm review-check >/dev/null'
    expect: |-
      healthy
      0 1
solution: |
  FROM python:3.12-alpine
  RUN adduser -D -H -u 10001 app
  WORKDIR /app
  COPY app.py .
  USER 10001
  EXPOSE 8080
  HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=1s \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/', timeout=2)"]
  CMD ["python", "app.py"]
```
