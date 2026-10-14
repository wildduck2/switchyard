---
id: environment-and-interpolation
title: Environment and interpolation
summary: "Compose has two separate mechanisms that both involve environment variables, and mixing them up causes most Compose confusion. Interpolation fills `${VAR}` placeholders in the Compose file itself, from your shell, `.env` and `--env-file`. The container environment is what the application sees, set with `environment`, `env_file`, `run -e` and the image's `ENV`. This lesson runs both with real output: the six interpolation forms with set, empty and unset variables, nesting, what is not supported, `$$`, keys, quotes and per-file interpolation; every `.env` syntax rule; `environment` in list and map form and the bare name that removes an image's variable; `env_file` with lists, `required: false`, `format: raw` and missing files; `run -e`, `--env-from-file` and `exec -e`; and all fifteen rows of the docs' precedence table, plus the rows where the docs are wrong."
minutes: 49
objectives:
  - Interpolate with `${VAR}`, `${VAR:-default}`, `${VAR-default}`, `${VAR:?error}`, `${VAR?error}`, `${VAR:+alt}` and `${VAR+alt}`, and predict each for a set, empty and unset variable
  - Escape `$` with `$$`, and know where Compose does not interpolate (keys, invalid names) and where it does although the docs say otherwise (single-quoted YAML)
  - "Write `.env` and `env_file` files by the syntax rules, and choose `format: raw` for values that must pass through as written"
  - "Set container variables with `environment`, `env_file`, `run -e`, `--env-from-file` and `exec -e`, and make an env file optional with `required: false`"
  - Predict which value a container sees when a variable is set in several places, including a bare name with no value
sources:
  - title: Set environment variables within your container's environment
    url: https://docs.docker.com/compose/how-tos/environment-variables/set-environment-variables/
  - title: Set, use, and manage variables in a Compose file with interpolation
    url: https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/
  - title: Environment variables precedence
    url: https://docs.docker.com/compose/how-tos/environment-variables/envvars-precedence/
  - title: "Compose file reference: interpolation"
    url: https://docs.docker.com/reference/compose-file/interpolation/
  - title: "Compose file reference: env_file and environment"
    url: https://docs.docker.com/reference/compose-file/services/#env_file
resources:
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
  - title: Compose source
    url: https://github.com/docker/compose/blob/main/cmd/compose/compose.go
    kind: tool
    note: "rawEnv (the `raw` env_file format, parsed like `docker run --env-file`) and projectOrName (the commands that load a project without reading env files). Quoted here from v5.5.1."
---

## Two different jobs

- **Interpolation** happens when Compose **reads the file**. Every `${VAR}` in `compose.yaml` is replaced with a value from your **shell**, from a file named **`.env`** in the project folder, or from files given with `--env-file`. The container never sees `.env` itself.
- The **container environment** is what the application inside sees. It comes from the image's `ENV`, and per service from `environment:`, `env_file:` and `docker compose run -e`.

(from the docs) "A container's environment is not set until there's an explicit entry in the service configuration to make this happen."

A first project, `~/lab/m08/env`:

```console runnable
$ cat .env app.env compose.yaml
APP_TAG=3.22
GREETING=hello-from-dotenv
LOG_LEVEL=debug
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

`cat` prints the three files one after the other: `.env` is the first two lines, `app.env` the third, then `compose.yaml`.

- `.env` holds `APP_TAG` and `GREETING`, for the placeholders in the file.
- `app.env` holds `LOG_LEVEL`, for the container.
- `image: alpine:${APP_TAG}` is filled from `.env`.
- `env_file: app.env` copies every line of `app.env` into the container.
- `GREETING: "${GREETING}"` copies a `.env` value into the container on purpose.
- `MODE: "${MODE:-dev}"` uses `dev` unless the shell sets `MODE`.

After `docker compose up -d`:

```console runnable
$ docker compose exec app sh -c 'echo $GREETING $MODE $LOG_LEVEL'
hello-from-dotenv dev debug
$ docker compose exec app env | sort
GREETING=hello-from-dotenv
HOME=/root
HOSTNAME=b57caa235814
LOG_LEVEL=debug
MODE=dev
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$ docker compose exec app sh -c "echo \${APP_TAG:-not set in the container}"
not set in the container
```

- The single quotes in the first command stop the node's shell from expanding the variables, so the container's `sh` expands them.
- `env | sort` lists the container's whole environment: the three variables Compose set, plus `HOME`, `HOSTNAME` (the container ID) and `PATH` from the image and the runtime.
- `APP_TAG` is not there. It was only used to pick the image. The last command escapes `$` with `\` so that the container's shell, not the node's, reads `${APP_TAG:-…}`.

### Seeing both jobs with `config`

`docker compose config` prints the file after interpolation, with `env_file` already merged into `environment`:

```console runnable
$ docker compose config
name: envdemo
services:
  app:
    command:
      - sleep
      - 1d
    environment:
      GREETING: hello-from-dotenv
      LOG_LEVEL: debug
      MODE: dev
    image: alpine:3.22
    networks:
      default: null
networks:
  default:
    name: envdemo_default
$ MODE=prod docker compose config | grep MODE
      MODE: prod
```

- `image: alpine:3.22`: `${APP_TAG}` is replaced.
- `environment` has three keys, sorted: `LOG_LEVEL` came from `app.env`, and the `env_file` key itself is gone.
- `MODE=prod` in the shell beats the `:-dev` default.

`--no-interpolate` prints the same model without filling anything in:

```console runnable
$ docker compose config --no-interpolate
name: envdemo
networks:
  default:
    name: envdemo_default
services:
  app:
    command:
      - sleep
      - 1d
    env_file:
      - path: /home/learner/lab/m08/env/app.env
        required: true
    environment:
      GREETING: ${GREETING}
      MODE: ${MODE:-dev}
    image: alpine:${APP_TAG}
    networks:
      default: null
```

- The placeholders are still there.
- `env_file` is kept, in its long form: an absolute `path` and `required: true`, the default.

`--environment` prints the variables Compose had for interpolation, which is the whole shell environment plus `.env`:

```console runnable
$ docker compose config --environment | grep -E "^(APP_TAG|GREETING|MODE|LOG_LEVEL|HOME|PATH)="
APP_TAG=3.22
GREETING=hello-from-dotenv
HOME=/home/learner
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$ docker compose config --environment | wc -l
19
```

- `APP_TAG` and `GREETING` come from `.env`; `HOME` and `PATH` from the node's shell.
- `MODE` is not listed: nothing set it, and a default written in the Compose file is not a variable.
- `LOG_LEVEL` is not listed either. `app.env` is for the container, not for interpolation.

```quiz
id: dotenv-container
question: A project's `.env` file contains `API_KEY=abc`. The service has no `environment` or `env_file`. What is `$API_KEY` inside the container?
options:
  - "`abc`"
  - text: Not set; `.env` only feeds interpolation in the Compose file
    correct: true
  - "`${API_KEY}`"
  - An error at startup
explain: 'To pass it on, write `environment: { API_KEY: "${API_KEY}" }`, or put it in a file named by `env_file`.'
```

### The other `no-` flags, and `--variables`

`config` has four more flags that each switch one processing step off, and one that reports on
interpolation instead of performing it. This file exercises all of them - a variable, an
`env_file`, a relative bind mount and a short-form port:

```console runnable
$ cat compose.yaml
name: cfgf
services:
  web:
    image: ${WEB_IMAGE:-busybox:1.36}
    command: sleep 100
    env_file: ./web.env
    environment:
      INLINE: set
    ports:
      - "8080:80"
    volumes:
      - ./data:/data
$ docker compose config
name: cfgf
services:
  web:
    command:
      - sleep
      - "100"
    environment:
      FROM_ENV_FILE: 'yes'
      INLINE: set
    image: busybox:1.36
    networks:
      default: null
    ports:
      - mode: ingress
        target: 80
        published: "8080"
        protocol: tcp
    volumes:
      - type: bind
        source: /home/learner/lab/cfgf/data
        target: /data
        bind: {}
networks:
  default:
    name: cfgf_default
```

Plain `config` resolved all four: the variable, the `env_file` into `environment`, `./data` into an
absolute path, and the short port into its long form. Each flag below is a diff against that
output, captured with the baseline in `/tmp/base.yml` and the flag's output in `/tmp/var.yml`.

**`--no-normalize`** leaves out what Compose adds but the file never wrote - the implicit default
network, both on the service and at the top level:

```console runnable
$ docker compose config > /tmp/base.yml
$ docker compose config --no-normalize > /tmp/var.yml; diff /tmp/base.yml /tmp/var.yml
--- /tmp/base.yml
+++ /tmp/var.yml
@@ -8,8 +8,6 @@
       FROM_ENV_FILE: 'yes'
       INLINE: set
     image: busybox:1.36
-    networks:
-      default: null
     ports:
       - mode: ingress
         target: 80
@@ -20,6 +18,3 @@
         source: /home/learner/lab/cfgf/data
         target: /data
         bind: {}
-networks:
-  default:
-    name: cfgf_default
```

**`--no-path-resolution`** leaves relative paths relative instead of resolving them against the
project directory:

```console runnable
$ docker compose config --no-path-resolution > /tmp/var.yml; diff /tmp/base.yml /tmp/var.yml
--- /tmp/base.yml
+++ /tmp/var.yml
@@ -17,7 +17,7 @@
         protocol: tcp
     volumes:
       - type: bind
-        source: /home/learner/lab/cfgf/data
+        source: ./data
         target: /data
         bind: {}
 networks:
```

That matters when the output is meant to be read elsewhere: a resolved path names *this* machine,
an unresolved one still names the project.

**`--no-env-resolution`** stops `env_file` being read and folded into `environment`, keeping the
`env_file` key instead:

```console runnable
$ docker compose config --no-env-resolution > /tmp/var.yml; diff /tmp/base.yml /tmp/var.yml
--- /tmp/base.yml
+++ /tmp/var.yml
@@ -5,8 +5,9 @@
       - sleep
       - "100"
     environment:
-      FROM_ENV_FILE: 'yes'
       INLINE: set
+    env_file:
+      - path: /home/learner/lab/cfgf/web.env
     image: busybox:1.36
     networks:
       default: null
```

The `env_file` path in that output is still absolute. Path resolution and env resolution are
separate steps, and this flag turns off only the second.

**`--no-consistency`** skips validation, and it is the one of the four with a visible exit status.
A file whose `depends_on` names a service that does not exist:

```console runnable
$ docker compose -f bad.yaml config; echo "exit=$?"
service "web" depends on undefined service "nosuchservice": invalid compose project
exit=1
$ docker compose -f bad.yaml config --no-consistency; echo "exit=$?"
name: cfgbad
services:
  web:
    depends_on:
      nosuchservice:
        condition: service_started
        required: true
    image: busybox:1.36
    networks:
      default: null
networks:
  default:
    name: cfgbad_default
exit=0
```

The dangling `depends_on` is printed in full, expanded to its long form with the defaults filled
in. The flag is for reading a file you cannot run yet, not for running it.

**`--variables`** answers a different question: not what the file means, but what it needs.

```console runnable
$ docker compose config --variables
NAME                REQUIRED            DEFAULT VALUE       ALTERNATE VALUE
WEB_IMAGE           false               busybox:1.36
```

One row per placeholder. `REQUIRED` is the `:?` form, `DEFAULT VALUE` the `:-` fallback and
`ALTERNATE VALUE` the `:+` form, all covered below. It reads a file's interpolation contract
without needing a single one of those variables to be set - which is why it works on a checkout
you have not configured yet.

## Interpolation

### The six braced forms

(from the docs) "Both braced (`${VAR}`) and unbraced (`$VAR`) expressions are supported." For braced expressions the docs list three pairs. The version with `:` treats an empty value like an unset one; the version without `:` only checks whether the variable is set.

| Form | `V=value` | `V=` (empty) | `V` unset |
| --- | --- | --- | --- |
| `${V}` and `$V` | `value` | empty | empty, with a warning |
| `${V:-default}` | `value` | `default` | `default` |
| `${V-default}` | `value` | empty | `default` |
| `${V:+replacement}` | `replacement` | empty | empty |
| `${V+replacement}` | `replacement` | `replacement` | empty |
| `${V:?message}` | `value` | error | error |
| `${V?message}` | `value` | empty | error |

The first five, run against one file in `~/lab/m08/forms`:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    labels:
      plain: "[${V}]"
      unbraced: "[$V]"
      dash_colon: "[${V:-default}]"
      dash: "[${V-default}]"
      plus_colon: "[${V:+replacement}]"
      plus: "[${V+replacement}]"
$ V=value docker compose config --format json | jq -c .services.app.labels
{"dash":"[value]","dash_colon":"[value]","plain":"[value]","plus":"[replacement]","plus_colon":"[replacement]","unbraced":"[value]"}
$ V= docker compose config --format json | jq -c .services.app.labels
{"dash":"[]","dash_colon":"[default]","plain":"[]","plus":"[replacement]","plus_colon":"[]","unbraced":"[]"}
$ env -u V docker compose config --format json | jq -c .services.app.labels
time="2026-09-30T06:04:19Z" level=warning msg="The \"V\" variable is not set. Defaulting to a blank string."
time="2026-09-30T06:04:19Z" level=warning msg="The \"V\" variable is not set. Defaulting to a blank string."
{"dash":"[default]","dash_colon":"[default]","plain":"[]","plus":"[]","plus_colon":"[]","unbraced":"[]"}
```

- Labels are used here because they take any string, and the brackets make an empty value visible.
- `V= docker compose …` sets `V` to the empty string for that one command; `env -u V` runs the command with `V` removed from the environment.
- With `V` empty, `${V-default}` stays empty and `${V+replacement}` still gives `replacement`: the variable **is set**.
- The warning is printed once per `${V}` and `$V` that had no value. The forms with a default or an alternative do not warn.

### Required values: `:?` and `?`

```console runnable
$ V=value docker compose config --format json | jq -c .services.app.labels
{"q_colon":"[value]"}
$ V= docker compose config --format json | jq -c .services.app.labels
error while interpolating services.app.labels.q_colon: required variable V is missing a value: V must be set and not empty
$ env -u V docker compose config --format json | jq -c .services.app.labels
error while interpolating services.app.labels.q_colon: required variable V is missing a value: V must be set and not empty
```

The label was `q_colon: "[${V:?V must be set and not empty}]"`.

- The error names the path in the model (`services.app.labels.q_colon`) and the variable, then adds your message after `: `.
- Compose stops before doing anything, so the error also stops `up`.

Without the colon, an empty value passes:

```console runnable
$ V= docker compose config --format json | jq -c .services.app.labels
{"q":"[]"}
$ env -u V docker compose config --format json | jq -c .services.app.labels
error while interpolating services.app.labels.q: required variable V is missing a value: V must be set
```

With no message at all, `${V:?}`, the error stops after the variable's name:

```console runnable
$ env -u V docker compose config --format json | jq -c .services.app.labels
error while interpolating services.app.labels.q_bare: required variable V is missing a value
```

### Nesting

(from the reference) "Interpolation can also be nested". The default can itself be a variable:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    labels:
      nested1: "[${V:-${FOO}}]"
      nested2: "[${V:-${FOO:-default}}]"
      nested3: "[${V:-$FOO and more}]"
$ env -u V FOO=foo docker compose config --format json | jq -c .services.app.labels
{"nested1":"[foo]","nested2":"[foo]","nested3":"[foo and more]"}
$ env -u V -u FOO docker compose config --format json | jq -c .services.app.labels
time="2026-09-30T06:06:44Z" level=warning msg="The \"FOO\" variable is not set. Defaulting to a blank string."
time="2026-09-30T06:06:44Z" level=warning msg="The \"FOO\" variable is not set. Defaulting to a blank string."
{"nested1":"[]","nested2":"[default]","nested3":"[ and more]"}
```

- With `FOO` unset too, the inner `${FOO}` and `$FOO` warn; `${FOO:-default}` does not.
- The default can mix text and variables: `$FOO and more`.

The message of `?` can be a variable as well, the reference's `${VARIABLE?$FOO}`:

```console runnable
$ env -u V FOO="set FOO to explain" docker compose config 2>&1
error while interpolating services.app.labels.q_nested: required variable V is missing a value: set FOO to explain
```

### What is not supported

(from the reference) "Other extended shell-style features, such as `${VARIABLE/foo/bar}`, are not supported by Compose." They are an error, not a warning:

```console runnable
$ V=foofoo docker compose config 2>&1; echo "exit $?"
invalid interpolation format for services.app.labels.replace.
You may need to escape any $ with another $.
[${V/foo/bar}]
exit 1
$ V=value docker compose config 2>&1; echo "exit $?"
invalid interpolation format for services.app.labels.substr.
You may need to escape any $ with another $.
[${V:0:2}]
exit 1
```

The shell's substring form `${V:0:2}` fails the same way. The last line of the error repeats the whole value that could not be read.

### When a `$` is not a variable

(from the reference) "Compose processes any string following a `$` sign as long as it makes it a valid variable definition - either an alphanumeric name (`[_a-zA-Z][_a-zA-Z0-9]*`) or a braced string starting with `${`. In other circumstances, it will be preserved without attempting to interpolate a value."

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    labels:
      digit: "[$1]"
      dash: "[$-]"
      trailing: "[cost 5$]"
      space: "[$ x]"
      pct: "[100$%]"
      dollars: "[$$V]"
      dollars_braced: "[$${V}]"
      name_then_dot: "[$V.txt]"
      name_underscore: "[$V_txt]"
$ V=value docker compose config | grep -A9 labels
time="2026-09-30T06:06:44Z" level=warning msg="The \"V_txt\" variable is not set. Defaulting to a blank string."
    labels:
      dash: '[$$-]'
      digit: '[$$1]'
      dollars: '[$$V]'
      dollars_braced: '[$${V}]'
      name_then_dot: '[value.txt]'
      name_underscore: '[]'
      pct: '[100$$%]'
      space: '[$$ x]'
      trailing: '[cost 5$$]'
```

- `$1`, `$-`, a `$` at the end, `$ ` and `$%` are kept. `config` prints each kept `$` as `$$`, so that its output is a valid Compose file that means the same thing.
- `$$V` and `$${V}` are the escape: one literal `$`, printed back as `$$`.
- `$V.txt` stops at the dot, which cannot be part of a name. `$V_txt` does not stop: `_` is allowed, so Compose looks for a variable called `V_txt`, warns and substitutes nothing. Write `${V}_txt`.

### `$$` and the container's own shell

(from the reference) "You can use a `$$` (double-dollar sign) when your configuration needs a literal dollar sign." It matters most in `command`, where the container's shell should do the expanding:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    command: ["sh", "-c", "echo compose=${V} shell=$${V} home=$$HOME"]
    environment:
      V: in-container
$ V=from-shell docker compose config | grep -A4 command
    command:
      - sh
      - -c
      - echo compose=from-shell shell=$${V} home=$$HOME
    environment:
$ V=from-shell docker compose run --rm -q app
compose=from-shell shell=in-container home=/root
```

- `${V}` was replaced by Compose with the node's `V`, before the container existed.
- `$${V}` reached the container as `${V}`, and `sh` read the container's own `V`.
- `$$HOME` became `$HOME`, the container's home folder.

Without the escape, a variable that only exists in the container is lost:

```console runnable
$ env -u V docker compose run --rm -q app; echo "exit $?"
time="2026-09-30T06:06:47Z" level=warning msg="The \"V\" variable is not set. Defaulting to a blank string."

exit 0
```

The command here was `["sh", "-c", "echo $V"]`. Compose turned `$V` into an empty string, so the container ran `echo` and printed an empty line.

### Quotes in the YAML do not matter

The docs' interpolation page says (from the docs) "Interpolation is applied for unquoted and double-quoted values." That rule is true of `.env` files (below). In `compose.yaml` the YAML parser removes the quotes first, and single-quoted values are interpolated too:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    labels:
      single: '[${V}]'
      double: "[${V}]"
      plain: x${V}x
$ V=value docker compose config --format json | jq -c .services.app.labels
{"double":"[value]","plain":"xvaluex","single":"[value]"}
```

The only way to keep a `$` in `compose.yaml` is `$$`.

### Keys are not interpolated

(from the reference) "Interpolation applies only to YAML values, not to keys." For the maps whose keys are free text, like `labels` and `environment`, the list form puts the key inside a value:

```console runnable
$ KEY=team docker compose config --format json 2>&1 | jq -c .services.app.labels
{"$$KEY":"map-form","$${KEY}_braced":"map-form-braced"}
$ KEY=team docker compose config --format json 2>&1 | jq -c ".services.app | {labels, environment}"
{"labels":{"team":"list-form"},"environment":{"team_ENV":"list-form"}}
```

- The first file had `"$KEY": map-form` and `${KEY}_braced: map-form-braced` as map keys. They were kept as written (and printed with `$$`).
- The second had `- "$KEY=list-form"` under `labels` and `- "${KEY}_ENV=list-form"` under `environment`. Both keys were filled in.

A service name is a key too, so it cannot come from a variable:

```console runnable
$ SVC=web TAG=1.37 docker compose config 2>&1
validating /home/learner/lab/m08/forms/compose.yaml: services additional properties '${SVC}' not allowed
```

The file had `services: ${SVC}: image: busybox:${TAG}`. The schema check sees a service literally named `${SVC}`, which is not a valid name.

### An unset variable is an empty string

(from the reference) "If Compose can't resolve a substituted variable and no default value is defined, it displays a warning and substitutes the variable with an empty string."

```console runnable
$ env -u UNSET_TAG docker compose config 2>&1; echo "exit $?"
time="2026-09-30T06:04:20Z" level=warning msg="The \"UNSET_TAG\" variable is not set. Defaulting to a blank string."
name: forms
services:
  app:
    image: 'busybox:'
    networks:
      default: null
networks:
  default:
    name: forms_default
exit 0
$ env -u UNSET_TAG docker compose up 2>&1; echo "exit $?"
time="2026-09-30T06:04:20Z" level=warning msg="The \"UNSET_TAG\" variable is not set. Defaulting to a blank string."
unable to get image 'busybox:': Error response from daemon: invalid reference format
exit 1
```

- The file had `image: "busybox:${UNSET_TAG}"`. `config` succeeds, with the warning, and prints `busybox:` (quoted because of the trailing colon).
- `up` fails only when the Engine refuses the reference. A value that happens to be valid when empty, like a label or a command argument, fails silently. That is what `:?` is for.

### Per file, before the merge

(from the reference) "interpolation is applied before a merge on a per-file basis." So a later file cannot rescue a variable that an earlier file requires:

```console runnable
$ cat base.yaml override.yaml
services:
  web:
    image: "busybox:${TAG:?set TAG to a busybox tag}"
services:
  web:
    image: busybox:1.37
$ env -u TAG docker compose -f base.yaml -f override.yaml config; echo "exit $?"
error while interpolating services.web.image: required variable TAG is missing a value: set TAG to a busybox tag
exit 1
```

`override.yaml` replaces the image, but `base.yaml` is interpolated on its own first, and fails. With a plain `${TAG}` the warning appears for a value that the merge then throws away:

```console runnable
$ cat base.yaml
services:
  web:
    image: "busybox:${TAG}"
    ports:
      - "${HOST_PORT:-8080}:80"
$ env -u TAG docker compose -f base.yaml -f override.yaml config 2>&1 | grep -E "level|image|published"
time="2026-09-30T06:08:34Z" level=warning msg="The \"TAG\" variable is not set. Defaulting to a blank string."
    image: busybox:1.37
        published: "8080"
```

Interpolation also runs before short forms are turned into long ones. The reference says why: (from the reference) "any values in a Compose file can be interpolated with variable substitution, including compact string notation for complex elements". With `--no-interpolate`, the port stays a string that nothing has parsed yet:

```console runnable
$ env -u TAG docker compose -f base.yaml config --no-interpolate 2>&1 | grep -E -A6 "ports|image"; echo "exit $?"
    image: busybox:${TAG}
    networks:
      default: null
    ports:
      - ${HOST_PORT:-8080}:80
exit 0
$ HOST_PORT=9090 TAG=1.37 docker compose -f base.yaml config --format json | jq -c ".services.web | {image, ports}"
{"image":"busybox:1.37","ports":[{"mode":"ingress","target":80,"published":"9090","protocol":"tcp"}]}
```

```quiz
id: interp-dash
question: "`V` is set to an empty string. What do `${V-fallback}` and `${V:-fallback}` become?"
options:
  - text: "Empty, and `fallback`"
    correct: true
  - "`fallback`, and `fallback`"
  - "Empty, and empty"
  - "`fallback`, and empty"
explain: "Without the colon, the form only asks whether the variable is set, and an empty `V` is set. With the colon, empty counts as missing."
```

```quiz
id: per-file-required
question: "`base.yaml` has `image: app:${TAG:?TAG is required}`, and `prod.yaml` sets `image: app:2.1` for the same service. `TAG` is unset. What does `docker compose -f base.yaml -f prod.yaml up` do?"
options:
  - text: "It fails with `required variable TAG is missing a value: TAG is required`"
    correct: true
  - "It runs `app:2.1`, because the later file wins"
  - "It runs `app:` after a warning"
  - "It asks for `TAG`"
explain: "Each file is interpolated on its own, before the merge. `base.yaml` fails before `prod.yaml` can replace the image."
```

## Where the interpolation values come from

The docs' order, highest first:

1. (from the docs) "Variables from your shell environment"
2. (from the docs) "Variables from a file set by `--env-file`"
3. (from the docs) "If `--env-file` is not set, variables from an `.env` file in the project directory"

```console runnable
$ cat .env config/.env.dev .env.override compose.yaml
TAG=v1.5
ONLY_IN_DOTENV=yes
TAG=v1.6
TAG=v1.7
services:
  web:
    image: "webapp:${TAG}"
    environment:
      ONLY_IN_DOTENV: ${ONLY_IN_DOTENV:-unset}
$ docker compose config | grep -E "image|ONLY"
      ONLY_IN_DOTENV: 'yes'
    image: webapp:v1.5
$ docker compose --env-file ./config/.env.dev config | grep -E "image|ONLY"
      ONLY_IN_DOTENV: unset
    image: webapp:v1.6
$ docker compose --env-file .env --env-file ./config/.env.dev config | grep -E "image|ONLY"
      ONLY_IN_DOTENV: 'yes'
    image: webapp:v1.6
$ docker compose --env-file ./config/.env.dev --env-file .env.override config | grep -E "image|ONLY"
      ONLY_IN_DOTENV: unset
    image: webapp:v1.7
$ TAG=v2.0 docker compose --env-file ./config/.env.dev config | grep -E "image"
    image: webapp:v2.0
```

- `.env` sets `TAG=v1.5` and `ONLY_IN_DOTENV=yes`; `config/.env.dev` sets `TAG=v1.6`; `.env.override` sets `TAG=v1.7`.
- `--env-file` **replaces** `.env`: `ONLY_IN_DOTENV` fell back to `unset`. To keep `.env`, name it too.
- With several `--env-file` flags, a later file overrides an earlier one.
- The shell beats every file.
- `'yes'` is quoted in the output because a bare `yes` is a boolean in YAML 1.1.

The path of `--env-file` is relative to the folder you run the command in, not to the Compose file:

```console runnable
$ cd config && docker compose -f ../compose.yaml --env-file .env.dev config | grep -E "image|ONLY"
      ONLY_IN_DOTENV: unset
    image: webapp:v1.6
```

A missing file stops Compose:

```console runnable
$ docker compose --env-file ./doesnotexist/.env.dev config; echo "exit $?"
couldn't find env file: /home/learner/lab/m08/prec/doesnotexist/.env.dev
exit 1
```

The docs show this error as `ERROR: Couldn't find env file: /home/user/./doesnotexist/.env.dev`. Compose v5.5.1 prints it in lower case, without `ERROR:`, with a clean absolute path.

The lesson on Compose's global options, later in this module, covers the rest of this: `COMPOSE_ENV_FILES`, `COMPOSE_DISABLE_ENV_FILE`, the second `.env` read when `.env` sets `COMPOSE_FILE`, and the `COMPOSE_*` keys that `.env` can hold.

```command
id: env-file-cmd
question: Print the resolved configuration of the Compose project in the current folder, interpolating from `staging.env` instead of `.env`.
accept:
  - docker compose --env-file staging.env config
  - docker compose --env-file=staging.env config
pattern: '^docker compose --env-file[ =]staging\.env config$'
```

## The `.env` file syntax

The same rules apply to `.env`, to `--env-file` files and to files named by `env_file`. One `.env` in `~/lab/m08/syntax` tries each rule from the docs. `cat -A` shows every line end as `$`, so trailing spaces are visible:

```console runnable
$ cat -A .env | head -40
# a comment line$
$
PLAIN=VAL$
DQ="VAL"$
SQ='VAL'$
COLON: VAL$
SPACES =   VAL   $
INLINE=VAL # comment$
NOSPACE=VAL# not a comment$
DQHASH="VAL # not a comment"$
DQCOMMENT="VAL" # comment$
SQDOLLAR='$PLAIN'$
SQBRACE='${PLAIN}'$
DQDOLLAR="$PLAIN"$
UNQDOLLAR=${PLAIN}-x$
ESCSQ='Let\'s go!'$
JSON="{\"hello\": \"json\"}"$
DQTAB="some\tvalue"$
SQTAB='some\tvalue'$
UNQTAB=some\tvalue$
DQNL="line1\nline2"$
MULTI='SOME$
VALUE'$
EMPTY=$
export EXPORTED=yes$
DEFAULTED=${DEV_MODE:-false}$
Y2=${PLAIN:+set}$
```

The Compose file copies each one into `environment` as `NAME: ${NAME}` (with brackets around `SPACES`, `INLINE` and `EMPTY` to show their edges), so `config` prints what each line became:

```console runnable
$ docker compose config
name: syntax
services:
  app:
    environment:
      COLON: VAL
      DEFAULTED: "false"
      DQ: VAL
      DQCOMMENT: VAL
      DQDOLLAR: VAL
      DQHASH: 'VAL # not a comment'
      DQNL: |-
        line1
        line2
      DQTAB: "some\tvalue"
      EMPTY: '[]'
      ESCSQ: Let's go!
      EXPORTED: 'yes'
      INLINE: '[VAL]'
      JSON: '{"hello": "json"}'
      MULTI: |-
        SOME
        VALUE
      NOSPACE: VAL# not a comment
      PLAIN: VAL
      SPACES: '[VAL]'
      SQ: VAL
      SQBRACE: $${PLAIN}
      SQDOLLAR: $$PLAIN
      SQTAB: some\tvalue
      UNQDOLLAR: VAL-x
      UNQTAB: some\tvalue
      Y2: set
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: syntax_default
```

Rule by rule:

- **Comments and blank lines.** A line starting with `#` and an empty line are skipped.
- **Delimiter.** (from the docs) "Delimiter separating key and value can be either `=` or `:`": `COLON: VAL` gives `VAL`.
- **Spaces.** (from the docs) "Spaces before and after value are ignored": `SPACES =   VAL   ` gives exactly `VAL` (the brackets in the output show no spaces). The space before `=` is dropped too.
- **Quotes.** `"VAL"` and `'VAL'` both give `VAL`; the quotes are not part of the value.
- **Inline comments, unquoted.** (from the docs) "Inline comments for unquoted values must be preceded with a space": `INLINE=VAL # comment` gives `VAL`, but `NOSPACE=VAL# not a comment` keeps everything.
- **Inline comments, quoted.** A `#` inside the quotes is text (`DQHASH`); a comment after the closing quote is dropped (`DQCOMMENT`).
- **Interpolation.** (from the docs) "Unquoted and double-quoted (`"`) values have interpolation applied": `DQDOLLAR="$PLAIN"` and `UNQDOLLAR=${PLAIN}-x` use `PLAIN` from the line above. `DEFAULTED` and `Y2` show the `:-` and `:+` forms working inside `.env`.
- **Single quotes are literal.** `SQDOLLAR='$PLAIN'` and `SQBRACE='${PLAIN}'` keep the `$`. `config` prints it as `$$`, the Compose-file escape for one `$`.
- **Escaped quotes.** `ESCSQ='Let\'s go!'` gives `Let's go!`, and `JSON="{\"hello\": \"json\"}"` gives `{"hello": "json"}`.
- **Escape sequences.** (from the docs) "Common shell escape sequences including `\n`, `\r`, `\t`, and `\\` are supported in double-quoted values." `DQTAB` holds a real tab (YAML shows it as `"some\tvalue"`, an escape inside double quotes), and `DQNL` a real line break. In single quotes (`SQTAB`) and without quotes (`UNQTAB`), `\t` stays two characters.
- **Several lines.** (from the docs) "Single-quoted values can span multiple lines": `MULTI` is `SOME`, a line break, `VALUE`. `|-` is YAML's block form for a string with line breaks.
- **Empty.** `EMPTY=` is set, to an empty string.
- **`export`.** `export EXPORTED=yes` works: the word `export` is dropped, so the same file can be `source`d by a shell. The docs do not mention this.

The docs' example of a variable used inside `.env`, run with the `DEFAULTED` line:

```console runnable
$ DEV_MODE=true docker compose config | grep DEFAULTED
      DEFAULTED: "true"
```

`config --environment` shows the same values before they reach the Compose file:

```console runnable
$ docker compose config --environment | grep -E "^(PLAIN|SPACES|MULTI|EMPTY|EXPORTED|DEFAULTED)="
DEFAULTED=false
EMPTY=
EXPORTED=yes
MULTI=SOME
PLAIN=VAL
SPACES=VAL
```

`MULTI` continues on the next line, `VALUE`, which the `grep` did not match.

### Errors and edge cases

A line that is not a key and a value stops Compose, with the line number:

```console runnable
$ docker compose config 2>&1; echo "exit $?"
failed to read /home/learner/lab/m08/syntax/.env: line 2: key cannot contain a space
exit 1
$ docker compose config 2>&1; echo "exit $?"
failed to read /home/learner/lab/m08/syntax/.env: line 2: key cannot contain a space
exit 1
$ docker compose config 2>&1; echo "exit $?"
failed to read /home/learner/lab/m08/syntax/.env: line 3: unterminated quoted value "abc
exit 1
```

- The first `.env` was `GOOD=1` and `not a valid line`. With no `=` or `:`, the whole line is read as a key, and a key cannot hold spaces.
- The second was `GOOD=1` and `BAD KEY=2`: the same error.
- The third was `GOOD=1` and `UNCLOSED="abc`. The parser looked for the closing quote on the next lines, and reports the line after the last one.

A key given twice keeps its last value:

```console runnable
$ cat .env; docker compose config --environment | grep "^A="
A=1
A=2
…
A=2
```

(The elided lines are warnings about the Compose file's other variables, which this `.env` no longer sets.)

A line can use variables from the lines above it, and from the shell, but not from lines below it:

```console runnable
$ cat .env; docker compose config --environment 2>&1 | grep -E "^(LATER|EARLIER)=|level"
LATER=${EARLIER}
EARLIER=first
time="2026-09-30T06:06:47Z" level=warning msg="The \"EARLIER\" variable is not set. Defaulting to a blank string."
…
EARLIER=first
LATER=
$ cat .env; docker compose config --environment | grep "^FROMSHELL="
FROMSHELL=${HOME}
…
FROMSHELL=/home/learner
```

`LATER` was read first, when `EARLIER` did not exist yet. The value is fixed at that moment, so `LATER` stays empty.

## The container environment

### `environment`, list form

(from the docs) "It supports both list and mapping syntax". The list form is `NAME=value`, or a bare `NAME`:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    environment:
      - LIST_SET=1
      - LIST_BARE
      - LIST_EMPTY=
      - LIST_INTERP=${DEBUG}
$ env -u DEBUG -u LIST_BARE docker compose config | grep -A6 environment
time="2026-09-30T06:07:24Z" level=warning msg="The \"DEBUG\" variable is not set. Defaulting to a blank string."
    environment:
      LIST_BARE: null
      LIST_EMPTY: ""
      LIST_INTERP: ""
      LIST_SET: "1"
    image: busybox:1.37
    networks:
$ env -u DEBUG -u LIST_BARE docker compose run --rm -q app env | grep ^LIST_
time="2026-09-30T06:07:24Z" level=warning msg="The \"DEBUG\" variable is not set. Defaulting to a blank string."
LIST_EMPTY=
LIST_INTERP=
LIST_SET=1
$ DEBUG=1 LIST_BARE=from-shell docker compose run --rm -q app env | grep ^LIST_
LIST_BARE=from-shell
LIST_EMPTY=
LIST_INTERP=1
LIST_SET=1
```

- `LIST_EMPTY=` sets an empty variable.
- `LIST_BARE` (no `=`) takes its value from the shell or `.env` when the container is created. When neither has it, `config` shows `null` and the container does not get the variable.
- `LIST_INTERP=${DEBUG}` does the same job as the bare name, with one difference, which the docs point out: (from the docs) "no warning is issued if the `DEBUG` variable in the shell environment is not set" for the bare name, while `${DEBUG}` warns. The results differ too: the bare name leaves the variable out, `${DEBUG}` sets it to an empty string.

### `environment`, map form

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    environment:
      MAP_SET: "1"
      MAP_NULL:
      MAP_EMPTY: ""
      MAP_BOOL: true
      MAP_NUM: 010
$ env -u MAP_NULL docker compose config --format json | jq -c .services.app.environment
{"MAP_BOOL":"true","MAP_EMPTY":"","MAP_NULL":null,"MAP_NUM":"8","MAP_SET":"1"}
$ MAP_NULL=from-shell docker compose config --format json | jq -c .services.app.environment
{"MAP_BOOL":"true","MAP_EMPTY":"","MAP_NULL":"from-shell","MAP_NUM":"8","MAP_SET":"1"}
$ env -u MAP_NULL docker compose run --rm -q app env | grep ^MAP_
MAP_BOOL=true
MAP_NUM=8
MAP_SET=1
MAP_EMPTY=
```

- `MAP_NULL:` with nothing after it is the map form of a bare name: the shell's value, or nothing.
- `MAP_EMPTY: ""` is an empty string. (The container's `env` happened to list it last.)
- `MAP_BOOL: true` became the string `true`. Compose turns YAML booleans and numbers into strings.
- `MAP_NUM: 010` became `8`: YAML read the leading zero as an octal number before Compose saw a string. Quote values like version numbers, ZIP codes and octal-looking IDs.

### A bare name removes the image's value

The reference says: (from the reference) "If the value is not resolved, the variable is unset and is removed from the service container environment." That includes a value set by the image's `ENV`. `lab/envimg` is `FROM busybox:1.37` plus `ENV VALUE=1.5`:

```console runnable
$ cat compose.yaml bare.env
services:
  from_environment:
    image: lab/envimg
    command: ["sleep", "1d"]
    environment:
      - VALUE
  from_env_file:
    image: lab/envimg
    command: ["sleep", "1d"]
    env_file: bare.env
VALUE
EMPTYVAL=
$ env -u VALUE docker compose up -d 2>&1 | grep -c Started
2
$ docker inspect --format "{{json .Config.Env}}" unset-from_environment-1 unset-from_env_file-1
["VALUE","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
["EMPTYVAL=","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","VALUE=1.5"]
$ docker image inspect --format "{{json .Config.Env}}" lab/envimg
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","VALUE=1.5"]
```

- Compose sent the bare name `VALUE`, with no `=`, to the Engine. The Engine reads an entry without `=` as "remove this variable", so the image's `VALUE=1.5` is gone from `from_environment`.
- The same bare `VALUE` line in an env file (`bare.env`) is simply dropped when nothing resolves it, so `from_env_file` keeps the image's `VALUE=1.5`. `EMPTYVAL=` stays, empty.

A one-off container of `from_environment`, started before the `up`, shows the variable missing:

```console runnable
$ env -u VALUE docker compose run --rm -q from_environment printenv VALUE; echo "exit $?"

exit 1
$ env -u VALUE docker compose run --rm -q from_environment printenv VALUE 2>/dev/null | od -c | head -2
0000000
```

`printenv` prints nothing and exits 1. The empty line comes from Compose on stderr: with stderr thrown away, `od -c` shows that stdout had zero bytes.

```quiz
id: bare-environment
question: "The image sets `ENV LEVEL=info`. The service has `environment: [LEVEL]`, and `LEVEL` is set neither in the shell nor in `.env`. What does the container see?"
options:
  - text: "No `LEVEL` at all: the bare name removes the image's value"
    correct: true
  - "`LEVEL=info`, from the image"
  - "`LEVEL=` (empty)"
  - "An error at `up`"
explain: "Compose passes the bare name to the Engine, which removes that variable from the image's environment. The same bare line in an `env_file` would be dropped instead, and the image's `info` would stay."
```

### `env_file`

`env_file` names one file or a list of them. Each line becomes a container variable:

```console runnable
$ cat conf/a.env conf/b.env compose.yaml
FROM_A=a
SHARED=from-a
FROM_B=b
SHARED=from-b
services:
  app:
    image: busybox:1.37
    env_file:
      - conf/a.env
      - conf/b.env
    environment:
      SHARED: from-environment
$ docker compose run --rm -q app env | grep -E "^(FROM_|SHARED)" | sort
FROM_A=a
FROM_B=b
SHARED=from-environment
$ docker compose config --no-interpolate | grep -A6 env_file
    env_file:
      - path: /home/learner/lab/m08/ef/conf/a.env
        required: true
      - path: /home/learner/lab/m08/ef/conf/b.env
        required: true
    environment:
      SHARED: from-environment
$ docker compose config | grep -A5 environment
    environment:
      FROM_A: a
      FROM_B: b
      SHARED: from-environment
    image: busybox:1.37
    networks:
```

- (from the reference) "For the same variable specified in two environment files, the value from the last file in the list stands": `b.env` beat `a.env` for `SHARED`.
- `environment` beat both.
- The paths are relative to the Compose file's folder. `config --no-interpolate` shows them made absolute. From another folder the result is the same:

```console runnable
$ cd ~ && docker compose -f /home/learner/lab/m08/ef/compose.yaml run --rm -q app env | grep -E "^(FROM_|SHARED)" | sort
FROM_A=a
FROM_B=b
SHARED=from-environment
```

The reference also says (from the reference) "As absolute paths prevent the Compose file from being portable, Compose warns you when such a path is used to set `env_file`." With `env_file: ~/lab/m08/ef/conf/a.env`, Compose v5.5.1 printed no warning:

```console runnable
$ docker compose config 2>&1 | head -8
name: ef
services:
  app:
    environment:
      FROM_A: a
      SHARED: from-a
    image: busybox:1.37
    networks:
```

### `environment` wins, even when empty or unset

(from the reference) "Environment variables declared in the `environment` section override these values. This holds true even if those values are empty or undefined."

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    env_file: conf/a.env
    environment:
      SHARED: ""
      FROM_A:
$ env -u FROM_A docker compose run --rm -q app env | grep -E "^(FROM_|SHARED)" | sort
SHARED=
$ env -u FROM_A docker compose config | grep -A4 environment
    environment:
      FROM_A: null
      SHARED: ""
    image: busybox:1.37
    networks:
```

`a.env` sets `FROM_A=a` and `SHARED=from-a`. `SHARED: ""` replaced its value with an empty one, and `FROM_A:` with nothing to resolve it removed `FROM_A` completely.

### `required: false`

(from the reference) "The `required` attribute defaults to `true`. When `required` is set to `false` and the `.env` file is missing, Compose silently ignores the entry." It needs the long form, a `path` and a `required` key:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    env_file:
      - conf/a.env
      - path: conf/local.env
        required: false
$ ls conf
a.env
b.env
$ docker compose run --rm -q app env | grep -E "^(FROM_|SHARED|LOCAL)" | sort
FROM_A=a
SHARED=from-a
$ docker compose run --rm -q app env | grep -E "^(FROM_|SHARED|LOCAL)" | sort
FROM_A=a
LOCAL=yes
SHARED=from-a
```

Between the two runs, `conf/local.env` was created with `LOCAL=yes`. This is the usual way to allow a personal, untracked override file.

With `required: true` (or the short form) and no file, every command that builds the model fails:

```console runnable
$ docker compose run --rm -q app env; echo "exit $?"
env file /home/learner/lab/m08/ef/conf/local.env not found: stat /home/learner/lab/m08/ef/conf/local.env: no such file or directory
exit 1
$ docker compose config; echo "exit $?"
env file /home/learner/lab/m08/ef/conf/local.env not found: stat /home/learner/lab/m08/ef/conf/local.env: no such file or directory
exit 1
$ docker compose config --no-interpolate 2>&1 | head -3; echo "exit $?"
name: ef
networks:
  default:
exit 0
```

`config --no-interpolate` does not read env files, so it still works.

### Which commands read env files

Commands that only look at running containers do not need the files. In the source, `projectOrName` loads the project with `cli.WithDiscardEnvFile` (from the source):

```go
p, _, err := o.ToProject(ctx, dockerCli, backend, services, cli.WithDiscardEnvFile, cli.WithoutEnvironmentResolution)
```

`ps`, `logs`, `down`, `stop`, `start`, `restart`, `kill`, `pause`, `rm`, `exec`, `cp`, `top`, `port`, `images`, `events`, `stats`, `wait`, `attach`, `commit`, `export` and `volumes` load the project this way. So after an env file disappears, a project can still be listed and removed, but not started again:

```console runnable
$ docker compose ps --format "{{.Service}} {{.State}}"; echo "exit $?"
from_env_file running
from_environment running
exit 0
$ docker compose up -d; echo "exit $?"
env file /home/learner/lab/m08/unset/bare.env not found: stat /home/learner/lab/m08/unset/bare.env: no such file or directory
exit 1
$ docker compose down 2>&1 | grep -c Removed; echo "exit ${PIPESTATUS[0]}"
3
exit 0
```

(`bare.env` was renamed after the project from the previous section started. `down` removed two containers and the network.)

### Interpolation inside an env file

(from the docs) "Interpolation in `.env` files is a Docker Compose CLI feature. It is not supported when running `docker run --env-file ...`." The same file, read both ways:

```console runnable
$ cat conf/i.env .env
PLAIN_REF=${HOME}
DQ_REF="${TAG:-none}"
SQ_REF='${TAG}'
QUOTED_JSON="{\"a\": 1}"
DOLLARS=pa$$word
LONE=pa$word
TAG=from-dotenv
$ docker compose run --rm -q app env | grep -E "_REF|JSON|DOLLARS|LONE" | sort
time="2026-09-30T06:07:28Z" level=warning msg="The \"word\" variable is not set. Defaulting to a blank string."
DOLLARS=pa$word
DQ_REF=from-dotenv
LONE=pa
PLAIN_REF=/home/learner
QUOTED_JSON={"a": 1}
SQ_REF=${TAG}
$ docker run --rm --env-file conf/i.env busybox:1.37 env | grep -E "_REF|JSON|DOLLARS|LONE" | sort
DOLLARS=pa$$word
DQ_REF="${TAG:-none}"
LONE=pa$word
PLAIN_REF=${HOME}
QUOTED_JSON="{\"a\": 1}"
SQ_REF='${TAG}'
```

- The service has `env_file: conf/i.env`, and the project's `.env` sets `TAG=from-dotenv`.
- Compose applied the `.env` rules: `${HOME}` and `${TAG:-none}` were filled from the shell and `.env`, the quotes were removed, `$$` became `$`, and `$word` became an empty string with a warning. A password containing `$` is damaged this way.
- `docker run --env-file` copied each line as it is, quotes, backslashes and dollars included.

### `format: raw`

(from the reference) "`raw` format lets you use an `env_file` with key=value items, but without any attempt from Compose to parse the value for interpolation. This let you pass values as-is, including quotes and `$` signs." In the source, it is the parser of `docker run --env-file` (from the source):

```go
// `raw` format allows to load env_file with the same parser used by docker run --env-file
dotenv.RegisterFormat("raw", rawEnv)
```

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    env_file:
      - path: conf/i.env
        format: raw
$ docker compose run --rm -q app env | grep -E "_REF|JSON|DOLLARS|LONE" | sort
DOLLARS=pa$$word
DQ_REF="${TAG:-none}"
LONE=pa$word
PLAIN_REF=${HOME}
QUOTED_JSON="{\"a\": 1}"
SQ_REF='${TAG}'
$ docker compose config | grep -A8 environment
    environment:
      DOLLARS: pa$$$$word
      DQ_REF: '"$${TAG:-none}"'
      LONE: pa$$word
      PLAIN_REF: $${HOME}
      QUOTED_JSON: '"{\"a\": 1}"'
      SQ_REF: '''$${TAG}'''
    image: busybox:1.37
    networks:
```

- The container got exactly the bytes of the file, the same as with `docker run --env-file`.
- `config` doubles every `$` so that its output, read again as a Compose file, gives the same values. `'''$${TAG}'''` is YAML's way to write a single-quoted string that contains single quotes.

`raw` is the only other format. Anything else fails, and an empty `format` means the default:

```console runnable
$ docker compose config; echo "exit $?"
unsupported env_file format "yaml"
exit 1
$ docker compose config | grep -A3 environment; echo "exit $?"
time="2026-09-30T06:07:29Z" level=warning msg="The \"word\" variable is not set. Defaulting to a blank string."
    environment:
      DOLLARS: pa$$word
      DQ_REF: from-dotenv
      LONE: pa
exit 0
```

The first file had `format: yaml`, the second `format: ""`.

```quiz
id: raw-format
question: "`secret.env` holds `DB_PASSWORD=s3cr$t`, and the service reads it with `env_file: secret.env`. What does the container get, and what fixes it?"
options:
  - text: "`s3cr` plus a warning about `t`; the long form with `format: raw`"
    correct: true
  - "`s3cr$t`; nothing needs fixing"
  - "An error; the value must be quoted with double quotes"
  - "`s3cr$t`, but only with `required: false`"
explain: "By default an env file is interpolated like `.env`, so `$t` is read as a variable. `format: raw` passes each value as written, like `docker run --env-file`. Single quotes (`'s3cr$t'`) would also work, but raw keeps any quotes in the value too."
```

### A bare name in an env file

The reference's env file rules end with (from the reference) "`VAL` may be omitted, in such cases the variable value is an empty string. `=VAL` may be omitted, in such cases the variable is unset." The precedence page says instead that a bare `VALUE` line in an env file takes its value from the shell or `.env`. The precedence page is right:

```console runnable
$ cat conf/bare.env
VALUE
EMPTYVAL=
$ env -u VALUE docker compose run --rm -q app env | grep -E "VALUE"
$ VALUE=from-shell docker compose run --rm -q app env | grep -E "VALUE"
VALUE=from-shell
$ env -u VALUE docker compose run --rm -q app env | grep -E "VALUE"
VALUE=from-dotenv
$ env -u VALUE docker compose config | grep -A3 environment
    environment:
      EMPTYVAL: ""
      VALUE: from-dotenv
    image: busybox:1.37
$ VALUE=from-shell docker run --rm --env-file conf/bare.env busybox:1.37 env | grep VALUE
VALUE=from-shell
```

- With nothing set, `VALUE` is left out. (`EMPTYVAL` does not contain the text `VALUE`, so the `grep` skips it.)
- The shell's value is used, and before the third run a `.env` with `VALUE=from-dotenv` was added, which is used as well.
- `docker run --env-file` does the same with the shell's value.

## `run -e`, `--env-from-file` and `exec -e`

Only the one-off commands take variables on the command line:

```console runnable
$ docker compose run --help | grep -E -- "-e, --env|--env-from-file|--no-deps"
  -e, --env stringArray             Set environment variables
      --env-from-file stringArray   Set environment variables from file
      --no-deps                     Don't start linked services
$ docker compose exec --help | grep -E -- "-e, --env"
  -e, --env stringArray   Set environment variables
$ docker compose --env-file .env up -e DATABASE_URL=x; echo "exit $?"
unknown shorthand flag: 'e' in -e
exit 1
$ docker compose up --env VALUE=1; echo "exit $?"
unknown flag: --env
exit 1
```

The docs' interpolation page shows `docker compose --env-file .env.dev up -e DATABASE_URL=…`. `up` has no `-e` and no `--env`: the variables of long-running services live in the Compose file.

`--env-from-file` reads a file for one `run`, and `-e` beats it:

```console runnable
$ docker compose run --rm -q --env-from-file run.env image_only printenv VALUE
from-file
$ docker compose run --rm -q --env-from-file run.env -e VALUE=from-flag image_only printenv VALUE
from-flag
```

`run.env` holds `VALUE=from-file`, and `image_only` is a service running `lab/envimg` with no environment of its own.

`exec -e` sets a variable for the one process it starts. The container's own environment does not change:

```console runnable
$ docker compose exec web printenv VALUE
1.7
$ docker compose exec -e VALUE=exec-only web printenv VALUE
exec-only
$ VALUE=1.4 docker compose exec -e VALUE web printenv VALUE
1.4
$ docker compose exec web printenv VALUE
1.7
```

`web` runs `lab/envimg` with `environment: VALUE: "1.7"`. `-e VALUE` with no value copies the shell's `VALUE`.

## Which value wins

(from the docs) The order is: "1. Set using `docker compose run -e` in the CLI. 2. Set with either the `environment` or `env_file` attribute but with the value interpolated from your shell or an environment file. 3. Set using just the `environment` attribute in the Compose file. 4. Use of the `env_file` attribute in the Compose file. 5. Set in a container image in the ENV directive."

The docs back it with a table of fifteen cases for a variable `VALUE`. Here they all are, against one project:

```console runnable
$ cat Dockerfile .env vals.env bare.env compose.yaml
FROM busybox:1.37
ENV VALUE=1.5
VALUE=1.3
VALUE=1.6
VALUE
services:
  plain:
    image: busybox:1.37
  image_only:
    image: lab/envimg
  env_file:
    image: lab/envimg
    env_file: vals.env
  environment:
    image: lab/envimg
    environment:
      VALUE: "1.7"
  both:
    image: lab/envimg
    env_file: vals.env
    environment:
      VALUE: "1.7"
  env_file_bare:
    image: lab/envimg
    env_file: bare.env
  environment_bare:
    image: lab/envimg
    environment:
      - VALUE
```

- The image `lab/envimg` sets `VALUE=1.5`. `.env` sets `1.3`, `vals.env` sets `1.6`, and `bare.env` is the bare name `VALUE`.
- The shell sets `1.4` (`VALUE=1.4 docker compose …`) or nothing (`env -u VALUE docker compose …`).

```console runnable
$ VALUE=1.4 docker compose run --rm -q plain printenv VALUE || echo "(not set)"

(not set)
$ VALUE=1.4 docker compose run --rm -q env_file printenv VALUE
1.6
$ VALUE=1.4 docker compose run --rm -q environment printenv VALUE
1.7
$ VALUE=1.4 docker compose run --rm -q image_only printenv VALUE
1.5
$ VALUE=1.4 docker compose run --rm -q -e VALUE=1.8 image_only printenv VALUE
1.8
$ VALUE=1.4 docker compose run --rm -q -e VALUE image_only printenv VALUE
1.4
$ env -u VALUE docker compose run --rm -q -e VALUE image_only printenv VALUE
1.3
$ VALUE=1.4 docker compose run --rm -q env_file_bare printenv VALUE
1.4
$ env -u VALUE docker compose run --rm -q env_file_bare printenv VALUE
1.3
$ VALUE=1.4 docker compose run --rm -q environment_bare printenv VALUE
1.4
$ env -u VALUE docker compose run --rm -q environment_bare printenv VALUE
1.3
$ VALUE=1.4 docker compose run --rm -q -e VALUE environment printenv VALUE
1.4
$ VALUE=1.4 docker compose run --rm -q -e VALUE=1.8 environment printenv VALUE
1.8
$ VALUE=1.4 docker compose run --rm -q -e VALUE=1.8 env_file printenv VALUE
1.8
$ VALUE=1.4 docker compose run --rm -q -e VALUE=1.8 both printenv VALUE
1.8
```

| # | What is set | Result | Why |
| --- | --- | --- | --- |
| 1 | shell and `.env` only | not set | nothing puts them into the container |
| 2 | `env_file` | `1.6` | beats the image's `ENV` |
| 3 | `environment` | `1.7` | beats the image's `ENV` |
| 4 | image only | `1.5` | the image's `ENV` |
| 5 | `-e VALUE=1.8` | `1.8` | `run -e` beats everything |
| 6 | `-e VALUE`, shell `1.4` | `1.4` | the bare name is filled from the shell |
| 7 | `-e VALUE`, no shell value | `1.3` | then from `.env` |
| 8 | bare line in `env_file`, shell `1.4` | `1.4` | filled from the shell |
| 9 | bare line in `env_file`, no shell value | `1.3` | then from `.env` |
| 10 | bare `environment`, shell `1.4` | `1.4` | filled from the shell |
| 11 | bare `environment`, no shell value | `1.3` | then from `.env` |
| 12 | `-e VALUE` and `environment: 1.7` | `1.4` | `-e` wins, filled from the shell |
| 13–15 | `-e VALUE=1.8` with anything else | `1.8` | `-e` wins |

All fifteen match the docs' table. Row 1's `printenv` printed nothing and exited 1; the empty line above `(not set)` is Compose's, on stderr.

### Where the docs' order is wrong

Rule 2 puts an interpolated value in `env_file` above a literal value in `environment`. It is not:

```console runnable
$ cat interp.env compose.yaml
VALUE=${FROM_SHELL}
services:
  app:
    image: busybox:1.37
    env_file: interp.env
    environment:
      VALUE: "1.7"
$ FROM_SHELL=1.4 docker compose run --rm -q app printenv VALUE
1.7
$ FROM_SHELL=1.4 docker compose config | grep -A2 environment
    environment:
      VALUE: "1.7"
    image: busybox:1.37
```

Interpolation happens first and only produces a value. After that, Compose puts `env_file` values into the service's environment and lets `environment` overwrite them, whatever their origin. The real order has four levels: `run -e`, then `environment`, then `env_file` (later files win), then the image's `ENV`.

### Cases the table leaves out

When nothing resolves a bare name, each of the three places behaves differently. The first command below still had `.env`. Before the other four, `.env` was moved away, and the shell has no `VALUE`:

```console runnable
$ VALUE=1.4 docker compose run --rm -q both printenv VALUE
1.7
$ env -u VALUE docker compose run --rm -q environment_bare printenv VALUE

$ env -u VALUE docker compose run --rm -q env_file_bare printenv VALUE
1.5
$ env -u VALUE docker compose run --rm -q -e VALUE image_only printenv VALUE || echo "(not set)"
1.5
$ env -u VALUE docker compose run --rm -q -e VALUE environment printenv VALUE || echo "(not set)"
1.7
```

- `both`: `environment` beat `env_file`, `1.7` over `1.6`.
- A bare name in `environment` removed the image's `1.5` (printenv printed nothing).
- A bare line in `env_file` was dropped, and the image's `1.5` stayed.
- A bare `-e VALUE` was dropped too: the image's `1.5` stayed, and `environment`'s `1.7` stayed.

```diagram compose-env
caption: "The container's value: `run -e` beats `environment`, which beats `env_file`, which beats the image's `ENV`. `${VAR}` is filled before any of this, from the shell, then `--env-file` or `.env`."
```

```quiz
id: env-vs-envfile
question: "`env_file` sets `LOG_LEVEL=${LEVEL}` and the shell has `LEVEL=debug`. `environment` sets `LOG_LEVEL: info`. What does the container see?"
options:
  - "`debug`: an interpolated value beats a literal one"
  - text: "`info`: `environment` beats `env_file`, wherever the value came from"
    correct: true
  - Both, joined
  - Whichever comes first in the file
explain: "Interpolation only produces the value `debug` for the `env_file` entry. Then `environment` overwrites it. The docs' rule that interpolated values rank above `environment` does not hold."
```

```command
id: env-show-vars
question: Print every variable Compose can use for interpolation in the current project, from the shell and the env files.
accept:
  - docker compose config --environment
pattern: '^docker compose config --environment$'
```

```mistakes
- **Expecting `.env` to reach the container.** It only feeds `${...}` in the Compose file. Pass a value on with `environment` or `env_file`.
- **`$VAR` in a command meant for the container.** Compose interpolates it first. Use `$$VAR`.
- **Writing `$NAME_suffix`.** The underscore belongs to the name, so Compose looks up `NAME_suffix`. Write `${NAME}_suffix`.
- **Single quotes in `compose.yaml` to stop interpolation.** They do not; only `$$` does. Single quotes stop it in `.env` and env files.
- **Unset variables becoming empty strings.** Use `${VAR:?message}` for anything required, remembering that each file is checked before the merge.
- **A password with `$` or quotes in an `env_file`.** The default format interpolates it. Use `format: raw`, or better, a secret.
- **A bare name in `environment` as a "use it if set".** When nothing sets it, it removes the image's value too.
- **Relying on the docs' rule 2.** An interpolated `env_file` value still loses to `environment`.
- **Unquoted `010` or `yes` in `environment`.** YAML turns them into `8` and a boolean. Quote them.
- **Committing `.env` files with real passwords.** Keep an example file in Git, and the real one out of it.
```

## Practice

```task
id: envdemo
title: Variables from three places
goal: |
  In `~/lab/m08/env`, create:

  - `.env` with `APP_TAG=3.22` and `GREETING=hello-from-dotenv`
  - `app.env` with `LOG_LEVEL=debug`
  - the `compose.yaml` from this lesson (project `envdemo`, service `app`), with one change: `env_file` is a list of `app.env` and an optional `local.env` that does not exist (`required: false`)

  Start it in the background.
setup: |
  mkdir -p /home/learner/lab/m08/env
hints:
  - "The long form of an `env_file` entry is a mapping with `path` and `required`."
  - "`docker compose config --no-interpolate` shows `env_file` as it is written, with absolute paths."
checks:
  - name: The container sees GREETING, MODE and LOG_LEVEL
    run: docker exec envdemo-app-1 sh -c 'echo $GREETING $MODE $LOG_LEVEL'
    expect: hello-from-dotenv dev debug
  - name: The image came from APP_TAG
    run: docker inspect -f '{{.Config.Image}}' envdemo-app-1
    expect: alpine:3.22
  - name: APP_TAG stayed out of the container
    run: docker exec envdemo-app-1 sh -c 'echo ${APP_TAG:-no APP_TAG}'
    expect: no APP_TAG
  - name: local.env is optional
    run: cd /home/learner/lab/m08/env && docker compose config --no-interpolate --format json 2>/dev/null | jq -c '[.services.app.env_file[] | [(.path | split("/") | last), .required]]'
    expect: '[["app.env",true],["local.env",false]]'
solution: |
  mkdir -p /home/learner/lab/m08/env && cd /home/learner/lab/m08/env
  printf 'APP_TAG=3.22\nGREETING=hello-from-dotenv\n' > .env
  printf 'LOG_LEVEL=debug\n' > app.env
  cat > compose.yaml <<'EOF'
  name: envdemo
  services:
    app:
      image: alpine:${APP_TAG}
      command: ["sleep", "1d"]
      env_file:
        - app.env
        - path: local.env
          required: false
      environment:
        GREETING: "${GREETING}"
        MODE: "${MODE:-dev}"
  EOF
  docker compose up -d
  cd ~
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
file: /home/learner/lab/m08/envfix/compose.yaml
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
before: printf 'APP_USER=shop\n' > /home/learner/lab/m08/envfix/.env
checks:
  - name: Without DB_PASSWORD, Compose refuses
    run: cd /home/learner/lab/m08/envfix && env -u DB_PASSWORD docker compose config >/dev/null 2>&1 && echo accepted || echo refused
    expect: refused
  - name: ALPINE_TAG defaults to 3.22
    run: cd /home/learner/lab/m08/envfix && env -u ALPINE_TAG DB_PASSWORD=x docker compose config --format json | jq -r .services.app.image
    expect: alpine:3.22
  - name: The container expands its own variables
    run: cd /home/learner/lab/m08/envfix && DB_PASSWORD=x docker compose run --rm app 2>/dev/null; docker compose down >/dev/null 2>&1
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

The refusal the first check looks for:

```console runnable
$ env -u DB_PASSWORD docker compose config; echo "exit $?"
error while interpolating services.app.environment.DB_PASSWORD: required variable DB_PASSWORD is missing a value: DB_PASSWORD must be set
exit 1
```

```exercise
id: rawpass
title: A password that must arrive as written
prompt: |
  `secret.env` holds two values that the program must receive exactly as they are written in the file, byte for byte:

  - `DB_PASSWORD=s3cr$t`
  - `API_TOKEN="abc"`, quotes included

  Today the container gets `s3cr` and `abc`, and Compose warns about a variable called `t`. Change only `compose.yaml` so that `docker compose run --rm -q app` prints `s3cr$t` and `"abc"`, with no warning. Do not edit `secret.env`.
file: /home/learner/lab/m08/rawpass/compose.yaml
lang: yaml
starter: |
  name: rawpass
  services:
    app:
      image: busybox:1.37
      command: ["printenv", "DB_PASSWORD", "API_TOKEN"]
      env_file: secret.env
before: printf 'DB_PASSWORD=s3cr$t\nAPI_TOKEN="abc"\n' > /home/learner/lab/m08/rawpass/secret.env
checks:
  - name: Both values arrive as written
    run: cd /home/learner/lab/m08/rawpass && docker compose run --rm -q app 2>/dev/null | tr '\n' ' '; docker compose down >/dev/null 2>&1
    expect: s3cr$t "abc"
  - name: No interpolation warning
    run: cd /home/learner/lab/m08/rawpass && docker compose config 2>&1 >/dev/null | grep -c 'not set'
    expect: "0"
  - name: secret.env is unchanged
    run: cat /home/learner/lab/m08/rawpass/secret.env | tr '\n' ' '
    expect: DB_PASSWORD=s3cr$t API_TOKEN="abc"
solution: |
  name: rawpass
  services:
    app:
      image: busybox:1.37
      command: ["printenv", "DB_PASSWORD", "API_TOKEN"]
      env_file:
        - path: secret.env
          format: raw
```
