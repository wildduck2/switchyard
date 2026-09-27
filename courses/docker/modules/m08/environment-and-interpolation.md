---
id: environment-and-interpolation
title: Environment and interpolation
summary: Compose has two separate mechanisms that both involve "environment variables", and mixing them up causes most Compose confusion. Interpolation fills `${VAR}` placeholders in the file itself, from your shell and a `.env` file. The container environment is what the application sees, set with `environment` and `env_file`. Learn both, their defaults and required values, and which value wins.
minutes: 17
objectives:
  - Interpolate `${VAR}`, `${VAR:-default}` and `${VAR:?error}` from the shell, `.env` and `--env-file`
  - Set container variables with `environment` and `env_file`
  - Predict which value wins when a variable is set in several places
  - Escape `$` with `$$` for values the container should expand itself
sources:
  - title: Set environment variables within your container's environment
    url: https://docs.docker.com/compose/how-tos/environment-variables/set-environment-variables/
  - title: Set, use, and manage variables in a Compose file with interpolation
    url: https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/
  - title: Environment variables precedence
    url: https://docs.docker.com/compose/how-tos/environment-variables/envvars-precedence/
resources:
  - title: "Compose file reference: interpolation"
    url: https://docs.docker.com/reference/compose-file/interpolation/
    kind: reference
    note: "Every interpolation form: defaults, required values, alternatives and escaping."
  - title: "Best practices for environment variables"
    url: https://docs.docker.com/compose/how-tos/environment-variables/best-practices/
    kind: guide
    note: "Keeping secrets out of .env files, and keeping configuration understandable."
  - title: "Pre-defined environment variables"
    url: https://docs.docker.com/compose/how-tos/environment-variables/envvars/
    kind: reference
    note: "COMPOSE_PROJECT_NAME, COMPOSE_FILE, COMPOSE_PROFILES and the other variables that configure Compose itself."
  - title: "Secrets in Compose"
    url: https://docs.docker.com/compose/how-tos/use-secrets/
    kind: docs
    note: "Mount passwords as files instead of passing them as environment variables."
---

## Two different jobs

- **Interpolation** happens when Compose **reads the file**. Every `${VAR}` in `compose.yaml` is replaced with a value from your **shell**, or from a file named **`.env`** next to the Compose file. The container never sees the `.env` file itself.
- The **container environment** is what the application inside sees, set per service with `environment:` and `env_file:`.

```
/root/lab/m08/env/
├── .env          APP_TAG=3.22, GREETING=hello-from-dotenv   (for interpolation)
├── app.env       LOG_LEVEL=debug                            (for the container)
└── compose.yaml
```

```yaml
name: envdemo
services:
  app:
    image: alpine:${APP_TAG}
    command: ["sleep", "1d"]
    env_file: app.env
    environment:
      GREETING: "${GREETING}"
      MODE: "${MODE:-dev}"
```

```console
$ docker compose up -d
$ docker compose exec app sh -c 'echo $GREETING $MODE $LOG_LEVEL'
hello-from-dotenv dev debug
$ MODE=prod docker compose config | grep MODE
      MODE: prod
```

`APP_TAG` and `GREETING` reached the file through `.env`. `LOG_LEVEL` went straight into the container through `env_file`. `MODE` fell back to its default until the shell set it, because **shell variables override `.env`**.

## Interpolation forms

| Form | Result |
| --- | --- |
| `${VAR}` | the value, or empty with a warning when unset |
| `${VAR:-default}` | `default` when unset or empty |
| `${VAR:?message}` | stops with `message` when unset or empty |
| `$$` | a literal `$`, left for the container's shell |

A required value turns a silent mistake into a clear error:

```console
$ docker compose config
error while interpolating services.app.environment.B: required variable UNSET_VAR is missing a value: UNSET_VAR must be set
```

`--env-file staging.env` replaces `.env` with another file, which is a simple way to keep one Compose file for several environments.

The `$$` escape matters for commands. In `command: ["sh", "-c", "echo $HOME"]`, Compose itself replaces `$HOME` with **your** home folder before the container starts. Write `$$HOME` and the container's shell sees `$HOME` and expands it inside the container.

```quiz
id: dotenv-container
question: A project's `.env` file contains `API_KEY=abc`. The service has no `environment` or `env_file`. What is `$API_KEY` inside the container?
options:
  - "`abc`"
  - text: Empty; `.env` only feeds interpolation in the Compose file
    correct: true
  - "`${API_KEY}`"
  - An error at startup
explain: 'To pass it on, write `environment: { API_KEY: "${API_KEY}" }` or use `env_file`.'
```

## Which value wins

When the same variable reaches a container from several places, Compose uses this order:

```diagram compose-env
```

The image's `ENV` is only a default. `environment:` beats `env_file:`, and anything interpolated from the shell or `.env` beats a value typed into the file. `docker compose run -e` beats everything, for that one run.

```quiz
id: env-vs-envfile
question: "`env_file` sets `LOG_LEVEL=debug`, and `environment` sets `LOG_LEVEL: info`. What does the container see?"
options:
  - "`debug`"
  - text: "`info`"
    correct: true
  - Both, joined
  - Whichever comes first in the file
explain: "`environment` is higher in the order than `env_file`."
```

```command
id: env-file-cmd
question: Print the resolved configuration of the Compose project in the current folder, interpolating from `staging.env` instead of `.env`.
accept:
  - docker compose --env-file staging.env config
  - docker compose --env-file=staging.env config
pattern: '^docker compose --env-file[ =]staging\.env config$'
```

```mistakes
- **Expecting `.env` to reach the container.** It only feeds `${...}` in the Compose file.
- **`$VAR` in a command meant for the container.** Compose interpolates it first. Use `$$VAR`.
- **Unset variables becoming empty strings.** Use `${VAR:?message}` for anything required.
- **Committing `.env` files with real passwords.** Keep an example file in Git, and the real one out of it.
```

## Practice

```task
id: envdemo
title: Variables from three places
goal: |
  In `/root/lab/m08/env`, create:

  - `.env` with `APP_TAG=3.22` and `GREETING=hello-from-dotenv`
  - `app.env` with `LOG_LEVEL=debug`
  - the `compose.yaml` shown in this lesson (project `envdemo`, service `app`)

  Start it in the background.
checks:
  - name: The container sees GREETING, MODE and LOG_LEVEL
    run: docker exec envdemo-app-1 sh -c 'echo $GREETING $MODE $LOG_LEVEL'
    expect: hello-from-dotenv dev debug
  - name: The image came from APP_TAG
    run: docker inspect -f '{{.Config.Image}}' envdemo-app-1
    expect: alpine:3.22
solution: |
  mkdir -p /root/lab/m08/env && cd /root/lab/m08/env
  printf 'APP_TAG=3.22\nGREETING=hello-from-dotenv\n' > .env
  printf 'LOG_LEVEL=debug\n' > app.env
  cat > compose.yaml <<'EOF'
  name: envdemo
  services:
    app:
      image: alpine:${APP_TAG}
      command: ["sleep", "1d"]
      env_file: app.env
      environment:
        GREETING: "${GREETING}"
        MODE: "${MODE:-dev}"
  EOF
  docker compose up -d
  cd /root
```

```exercise
id: envfix
title: Defaults, required values and escaping
prompt: |
  This Compose file has three problems. Fix them so that:

  - `ALPINE_TAG` defaults to `3.22` when it is not set
  - Compose **refuses to start** with a clear error when `DB_PASSWORD` is not set
  - the command prints the container's own `DB_HOST` and `APP_USER`, so that `docker compose run --rm app` prints `db=db user=shop`

  The checker writes `.env` with `APP_USER=shop` next to your file.
file: /root/lab/m08/envfix/compose.yaml
lang: yaml
starter: |
  name: envfix
  services:
    app:
      image: alpine:${ALPINE_TAG}
      command: ["sh", "-c", "echo db=$DB_HOST user=$APP_USER"]
      environment:
        DB_HOST: db
        APP_USER: ${APP_USER}
        DB_PASSWORD: ${DB_PASSWORD}
before: printf 'APP_USER=shop\n' > /root/lab/m08/envfix/.env
checks:
  - name: Without DB_PASSWORD, Compose refuses
    run: cd /root/lab/m08/envfix && env -u DB_PASSWORD docker compose config >/dev/null 2>&1 && echo accepted || echo refused
    expect: refused
  - name: ALPINE_TAG defaults to 3.22
    run: cd /root/lab/m08/envfix && env -u ALPINE_TAG DB_PASSWORD=x docker compose config --format json | jq -r .services.app.image
    expect: alpine:3.22
  - name: The container expands its own variables
    run: cd /root/lab/m08/envfix && DB_PASSWORD=x docker compose run --rm app 2>/dev/null; docker compose down >/dev/null 2>&1
    expect: db=db user=shop
solution: |
  name: envfix
  services:
    app:
      image: alpine:${ALPINE_TAG:-3.22}
      command: ["sh", "-c", "echo db=$$DB_HOST user=$$APP_USER"]
      environment:
        DB_HOST: db
        APP_USER: ${APP_USER}
        DB_PASSWORD: ${DB_PASSWORD:?DB_PASSWORD must be set}
```
