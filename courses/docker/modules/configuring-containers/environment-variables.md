---
id: environment-variables
title: Environment variables
summary: Most images are configured through environment variables. Learn which ones Docker sets for you, how to pass your own with `-e` and `--env-file`, which value wins when the same name is set twice, and why they are the wrong place for secrets.
minutes: 14
objectives:
  - Pass variables with `-e KEY=VALUE`, and copy one from your shell with `-e KEY`
  - Write an env file and load it with `--env-file`
  - Predict which value wins between the image, env files and `-e`
  - Inspect a container's environment, and know that it is fixed at creation
sources:
  - title: "Running containers: environment variables"
    url: https://docs.docker.com/engine/containers/run/#environment-variables
  - title: "docker container run: --env, --env-file"
    url: https://docs.docker.com/reference/cli/docker/container/run/#env
  - title: Overriding container defaults
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/overriding-container-defaults/
resources:
  - title: "The Twelve-Factor App: Config"
    url: https://12factor.net/config
    kind: article
    note: "The case for keeping configuration in environment variables, separate from the code and the image."
  - title: "environ(7)"
    url: https://man7.org/linux/man-pages/man7/environ.7.html
    kind: reference
    note: "What the environment of a Linux process is, and the conventional variables such as PATH and HOME."
  - title: "Set environment variables in Compose"
    url: https://docs.docker.com/compose/how-tos/environment-variables/set-environment-variables/
    kind: docs
    note: "The same ideas in a Compose file: environment and env_file. [[compose]] goes deeper."
  - title: "Docker Security Cheat Sheet (OWASP)"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Why secrets do not belong in environment variables, and what to use instead."
---

## Configuration from the outside

The same image should run in development, in tests and in production. What changes between them, such as a database address, a log level or a feature flag, has to come from outside the image. Environment variables are the most common way to do that, and most official images document the variables they read. `postgres` needs `POSTGRES_PASSWORD`, `nginx` reads `NGINX_ENTRYPOINT_QUIET_LOGS`, and so on.

Docker sets a few variables in every Linux container on its own:

| Variable | Value |
| --- | --- |
| `PATH` | Common binary directories, such as `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` |
| `HOSTNAME` | The container's hostname, by default its short ID |
| `HOME` | The home directory of the container's user, `/root` for root |
| `TERM` | `xterm`, only when you pass `-t` |

```console
$ docker run --rm alpine env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=1e79b72d4ef8
HOME=/root
```

## -e: one variable at a time

`-e KEY=VALUE` (long form `--env`) sets a variable. Repeat it for more. Quote the whole pair when the value has spaces, so your shell passes it as one argument:

```sh
docker run --rm -e APP_MODE=production -e 'GREETING=hello there' alpine env
```

`-e KEY` without a value copies the variable from **your** shell into the container. If it is not set in your shell, the container does not get it at all:

```console
$ export today=Sunday
$ docker run --rm -e today -e not_set_here alpine env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=5b1d0a7c33e2
today=Sunday
HOME=/root
```

`-e EMPTY=` sets a variable to the empty string, which is different from not setting it. Programs often treat the two differently.

```quiz
id: e-passthrough
question: "Your shell has `DB_HOST=db.internal` exported. What does `docker run --rm -e DB_HOST alpine printenv DB_HOST` print?"
options:
  - Nothing, because no value was given
  - text: "`db.internal`"
    correct: true
  - "`DB_HOST`"
  - An error about a missing value
explain: A name without `=` copies the value from the shell that runs the `docker` command.
```

## --env-file: many variables from a file

Long `docker run` lines get hard to read. Put the variables in a file, one `KEY=VALUE` per line, and load it with `--env-file`:

```sh
mkdir -p /root/lab/m02
cat > /root/lab/m02/demo.env <<'EOF'
# app settings
APP_PORT=8000
APP_DEBUG=false
EOF
docker run --rm --env-file /root/lab/m02/demo.env alpine env
```

The format is simpler than a shell script, and it has a few rules worth knowing:

- Lines starting with `#` and empty lines are ignored.
- A line with just `KEY` copies the value from your shell, like `-e KEY`.
- **No spaces around `=`.** `APP_PORT = 8000` fails with `variable 'APP_PORT ' contains whitespaces`.
- **Quotes are kept.** `NAME="web app"` gives a value of `"web app"`, quote marks included. Leave them out: `NAME=web app`.
- Nothing is expanded. `URL=http://$HOST/` keeps the text `$HOST`.

```warning The file is not a shell script
Env files that work with `source` in a shell can behave differently with `--env-file`, because of the quoting rule. When a value suddenly contains quote marks, this is why.
```

## Which value wins

The same name can be set in several places. From lowest to highest priority:

```diagram env-precedence
```

- Variables baked into the image with `ENV` are the base.
- `--env-file` overrides them. With several files, or a name repeated in one file, the **last** one wins.
- `-e` overrides everything, no matter where it appears on the command line.

```console
$ docker image inspect -f '{{json .Config.Env}}' nginx:alpine
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","NGINX_VERSION=1.29.1","NJS_VERSION=0.9.1","PKG_RELEASE=1"]
$ docker run --rm -e NGINX_VERSION=custom nginx:alpine printenv NGINX_VERSION
custom
$ docker run --rm -e APP_PORT=9000 --env-file /root/lab/m02/demo.env alpine printenv APP_PORT
9000
```

Overriding a variable like `NGINX_VERSION` changes the environment only. It does not change the nginx binary in the image. Images use such variables for information or for their startup scripts.

```quiz
id: env-wins
question: "`app.env` contains `LOG_LEVEL=info`. The image sets `ENV LOG_LEVEL=warn`. You run `docker run -e LOG_LEVEL=debug --env-file app.env myapp`. What is `LOG_LEVEL` in the container?"
options:
  - "`warn`"
  - "`info`, because `--env-file` comes later on the line"
  - text: "`debug`"
    correct: true
  - It depends on the order the image reads them
explain: "`-e` beats `--env-file`, which beats the image's `ENV`, regardless of the order of the flags."
```

## Looking at a container's environment

Two ways, from the outside and from the inside:

```sh
docker run -d --name env-look -e APP_MODE=staging alpine sleep 1d
docker inspect -f '{{json .Config.Env}}' env-look
docker exec env-look printenv APP_MODE
```

The environment is part of the container's configuration and is **fixed when the container is created**. There is no command to change it later. To use a new value, remove the container and create it again.

`docker exec -e` sets a variable only for the process that `exec` starts. The container's own environment stays the same:

```console
$ docker exec -e APP_MODE=test env-look printenv APP_MODE
test
$ docker exec env-look printenv APP_MODE
staging
```

```warning Environment variables are not secret
Anyone who can run `docker inspect` on the host sees every variable in plain text. They also show up in crash reports, debug pages and child processes. Keep passwords and keys out of them where you can. [[security]] shows better options.
```

```quiz
id: env-change
question: A running container was started with `-e FEATURE_X=off`. How do you turn the feature on for that container's main process?
options:
  - "`docker exec -e FEATURE_X=on NAME`"
  - "`docker update --env FEATURE_X=on NAME`"
  - text: Remove the container and create a new one with `-e FEATURE_X=on`
    correct: true
  - Restart it with `docker restart -e FEATURE_X=on NAME`
explain: The environment is fixed at creation. `docker exec -e` only affects the new process it starts, and `docker update` and `docker restart` have no environment options.
```

```command
id: inspect-env
question: Print the environment of the container `env-look` as JSON, using `docker inspect` and a format template.
accept:
  - docker inspect -f '{{json .Config.Env}}' env-look
  - docker inspect --format '{{json .Config.Env}}' env-look
  - docker container inspect -f '{{json .Config.Env}}' env-look
  - docker container inspect --format '{{json .Config.Env}}' env-look
  - docker inspect -f "{{json .Config.Env}}" env-look
pattern: '^docker (container )?inspect (-f|--format)[ =]([''"])\{\{ ?json \.Config\.Env ?\}\}\3 env-look$'
```

```mistakes
- **Spaces around `=` in an env file.** Docker refuses the file.
- **Quotes in an env file.** They become part of the value.
- **Expecting `-e KEY` to fail when `KEY` is unset.** The variable is silently left out.
- **Changing a variable with `docker exec -e`.** Only that one process sees it.
- **Putting secrets in `-e`.** They are visible to anyone with access to the Docker daemon.
```

## Practice

```task
id: envdemo
title: Mix a file and a flag
goal: |
  Create `/root/lab/m02/app.env` containing `APP_PORT=8000` and `APP_DEBUG=false`. Then run `alpine` in the background as `envdemo`, running `sleep 1d`, with `APP_MODE=production` set on the command line and the rest loaded from your file.
hints:
  - "`mkdir -p /root/lab/m02` first if the folder does not exist."
  - "Use `-e` for `APP_MODE` and `--env-file` for the file."
checks:
  - name: envdemo is running
    run: docker inspect -f '{{.State.Running}}' envdemo
    expect: "true"
  - name: APP_MODE, APP_PORT and APP_DEBUG are set
    run: docker exec envdemo printenv APP_MODE APP_PORT APP_DEBUG
    match: '^production\n8000\nfalse$'
  - name: The values came from the file
    run: grep -qx 'APP_PORT=8000' /root/lab/m02/app.env && grep -qx 'APP_DEBUG=false' /root/lab/m02/app.env && echo file-ok
    expect: file-ok
solution: |
  mkdir -p /root/lab/m02
  printf 'APP_PORT=8000\nAPP_DEBUG=false\n' > /root/lab/m02/app.env
  docker run -d --name envdemo -e APP_MODE=production --env-file /root/lab/m02/app.env alpine sleep 1d
```

```task
id: envover
title: Override a variable from the image
goal: The `nginx:alpine` image sets `NGINX_VERSION`. Run a container named `envover` from it that sets `NGINX_VERSION` to `custom` and runs `printenv NGINX_VERSION` instead of the web server. Keep the container after it exits.
hints:
  - Arguments after the image name replace the command.
checks:
  - name: envover printed custom
    run: docker logs envover
    expect: custom
  - name: The value came from the command line
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' envover | grep -x 'NGINX_VERSION=custom'
    expect: NGINX_VERSION=custom
solution: docker run --name envover -e NGINX_VERSION=custom nginx:alpine printenv NGINX_VERSION
```

```exercise
id: web-env-file
title: Write an env file for a web app
prompt: |
  Write an env file that configures a web app with these four variables:

  - `APP_NAME` set to `switchyard web` (with the space, no quote marks in the value)
  - `APP_PORT` set to `8080`
  - `LOG_LEVEL` set to `info`
  - `FEATURE_BETA` set to an **empty** value

  Add a comment line at the top describing the file. The checker runs a container with `--env-file` and reads the values back.
file: /root/lab/m02/web.env
lang: shell
starter: |
  # web app settings
lint:
  - name: No spaces around =
    not: '^\s*[A-Za-z_][A-Za-z0-9_]*\s+=|^\s*[A-Za-z_][A-Za-z0-9_]*=[ \t]'
  - name: No quote marks around values
    not: '^[A-Za-z_][A-Za-z0-9_]*=["'']'
checks:
  - name: Docker accepts the file
    run: docker run --rm --env-file /root/lab/m02/web.env alpine true && echo accepted
    expect: accepted
  - name: APP_NAME is switchyard web, without quotes
    run: docker run --rm --env-file /root/lab/m02/web.env alpine printenv APP_NAME
    expect: switchyard web
  - name: APP_PORT and LOG_LEVEL are set
    run: docker run --rm --env-file /root/lab/m02/web.env alpine sh -c 'echo "$APP_PORT $LOG_LEVEL"'
    expect: 8080 info
  - name: FEATURE_BETA is set and empty
    run: docker run --rm --env-file /root/lab/m02/web.env alpine sh -c 'if [ "${FEATURE_BETA+set}" = set ] && [ -z "$FEATURE_BETA" ]; then echo empty; else echo "missing or not empty"; fi'
    expect: empty
solution: |
  # web app settings
  APP_NAME=switchyard web
  APP_PORT=8080
  LOG_LEVEL=info
  FEATURE_BETA=
```
