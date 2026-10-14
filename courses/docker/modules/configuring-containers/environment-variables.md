---
id: environment-variables
title: Environment variables
summary: Most images are configured through environment variables. See which ones Docker and runc set for you, pass your own with `-e` and `--env-file`, follow a duplicated name from the CLI to runc to find which value wins, and see why they are not a place for secrets.
minutes: 25
objectives:
  - Name the variables Docker sets, and say where `HOME` comes from when you change the user
  - Pass variables with `-e NAME=value`, copy one from your shell with `-e NAME`, and remove an image's variable with a bare name
  - Write an env file that `--env-file` reads the way you expect (comments, quotes, whitespace, no expansion) and read its errors
  - Predict which value wins between the image, several env files and `-e`, and show where duplicates are removed
  - Inspect a container's environment, and know that it is fixed at creation and visible to anyone with access to the host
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
  - title: "docker/cli pkg/kvfile"
    url: https://github.com/docker/cli/blob/v29.8.1/pkg/kvfile/kvfile.go
    kind: tool
    note: "The parser behind --env-file and --label-file, with the file format in its package comment."
  - title: "Docker Security Cheat Sheet (OWASP)"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Why secrets do not belong in environment variables, and what to use instead."
---

## Configuration from the outside

The same image should run in development, in tests and in production. What changes between them, a database address, a log level, a feature flag, has to come from outside the image. Environment variables are the usual way: every process has a list of `NAME=value` strings, and its children inherit it.

### What Docker sets on its own

```console runnable
$ docker run --rm alpine:3.22 env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=f32e4a106960
HOME=/root
```

The docs list them: "The following environment variables are set for Linux containers":

| Variable | Value (from the docs) |
| --- | --- |
| `HOME` | "Set based on the value of USER" |
| `HOSTNAME` | "The hostname associated with the container" |
| `PATH` | "Includes popular directories, such as /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" |
| `TERM` | "xterm if the container is allocated a pseudo-TTY" |

- **`PATH`**: the image's own `ENV PATH` (alpine sets this one), or Docker's default when the image has none.
- **`HOSTNAME=f32e4a106960`**: the container's hostname, by default the first 12 characters of its ID.

```console runnable
$ docker run --rm -t alpine:3.22 env | tr -d '\r'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=d80eed0322a4
TERM=xterm
HOME=/root
```

**`TERM=xterm`**: only with `-t`. (`tr -d '\r'` removes the carriage returns a terminal adds, [[containers-from-zero]].)

### Where HOME comes from

The daemon writes `PATH`, `HOSTNAME` and `TERM`. `HOME` is added later, by runc, just before it starts the process:

```go
	// If HOME is not found in env, get it from container's /etc/passwd and add.
	if !homeIsSet {
		home, err := getUserHome(uid)
		if err != nil {
			// For backward compatibility, don't return an error, but merely log it.
			logrus.WithError(err).Debugf("HOME not set in process.env, and getting UID %d homedir failed", uid)
		}

		out = append(out, "HOME="+home)
	}
```

(from the source, runc `libcontainer/env.go`). If `HOME` is missing or empty, runc reads the user's home directory from the container's `/etc/passwd`, and falls back to `/`.

```console runnable
$ docker run --rm alpine:3.22 grep -E '^(root|daemon|nobody):' /etc/passwd
root:x:0:0:root:/root:/bin/sh
daemon:x:2:2:daemon:/sbin:/sbin/nologin
nobody:x:65534:65534:nobody:/:/sbin/nologin
```

```console runnable
$ for u in daemon nobody 1234; do docker run --rm -u $u alpine:3.22 printenv HOME; done; docker run --rm -e HOME= alpine:3.22 printenv HOME; docker run --rm -e HOME=/data alpine:3.22 printenv HOME
/sbin
/
/
/root
/data
```

- **`/sbin`**: `daemon`'s home in the image's `/etc/passwd`.
- **`/`** for `nobody`: its home in that file is `/`. **`/`** for `1234`: no such user, so the default.
- **`/root`** for `-e HOME=`: an empty `HOME` is dropped and replaced, as the comment says.
- **`/data`**: a non-empty `HOME` is kept.

```console runnable
$ docker run --rm -u nobody alpine:3.22 env | grep HOME; docker run --rm -u 1234 alpine:3.22 env | grep HOME; docker run --rm -w /tmp -u 1234 alpine:3.22 sh -c 'echo $HOME; cd; pwd'
HOME=/
HOME=/
/
/
```

**`HOME=/`** for both, and `cd` with no argument goes to `$HOME`: `/`.

## -e: one variable at a time

`-e NAME=value` (long form `--env`) sets a variable. Repeat it for more. Quote the whole pair when the value has spaces, so your shell passes it as one argument:

```console runnable
$ docker run --rm -e APP_MODE=production -e 'GREETING=hello there' alpine:3.22 env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=87996f39bcab
APP_MODE=production
GREETING=hello there
HOME=/root
```

**`GREETING=hello there`**: one argument, one variable, spaces kept.

### -e NAME copies from your shell

"If you name an environment variable without specifying a value, the current value of the named variable on the host is propagated into the container's environment" (from the docs). The CLI does the lookup:

```go
func ValidateEnv(val string) (string, error) {
	k, _, hasValue := strings.Cut(val, "=")
	if k == "" {
		return "", errors.New("invalid environment variable: " + val)
	}
	if hasValue {
		// val contains a "=" (but value may be an empty string)
		return val, nil
	}
	if envVal, ok := os.LookupEnv(k); ok {
		return k + "=" + envVal, nil
	}
	return val, nil
}
```

(from the source, `docker/cli` `opts/env.go`)

```console runnable
$ export today=Sunday; docker run --name e1 -e today -e not_set_here alpine:3.22 env; docker inspect -f '{{json .Config.Env}}' e1
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=c94f6de7e5df
today=Sunday
HOME=/root
["today=Sunday","not_set_here","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

- **`today=Sunday`**: found in the shell running `docker`, sent as `today=Sunday`.
- **`not_set_here`** is missing from `env`, but **`"not_set_here"`** is in `.Config.Env`: not found, so `ValidateEnv` returned the bare name, and the daemon stored it.
- **`PATH=…`** at the end of `.Config.Env`: the image's variables are added after yours, unless you set the same name.

### A bare name unsets

The daemon treats a name without `=` as an instruction to remove it:

```go
	for _, value := range overrides {
		// Values w/o = means they want this env to be removed/unset.
		before, _, ok := strings.Cut(value, "=")
		if !ok {
			// no "=" in value
			if i, exists := cache[value]; exists {
				defaults[i] = "" // Used to indicate it should be removed
			}
			continue
		}
```

(from the source, moby `daemon/container/env.go`)

```console runnable
$ docker image inspect -f '{{json .Config.Env}}' nginx:alpine; docker run --rm -e NJS_VERSION nginx:alpine printenv NJS_VERSION; echo "exit $?"; docker run --rm -e NJS_VERSION= nginx:alpine printenv NJS_VERSION; echo "exit $?"
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","NGINX_VERSION=1.31.6","PKG_RELEASE=1","DYNPKG_RELEASE=1","NJS_VERSION=1.0.1","NJS_RELEASE=1","ACME_VERSION=0.4.1"]
exit 1

exit 0
```

- **`"NJS_VERSION=1.0.1"`** in the image.
- **`exit 1`** and no output for `-e NJS_VERSION` (unset in the shell): `printenv` found nothing. The bare name replaced the image's variable, and then nothing set it.
- An empty line and **`exit 0`** for `-e NJS_VERSION=`: set, to the empty string.

```console runnable
$ env -u HOSTNAME docker run --rm -e HOSTNAME alpine:3.22 env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOME=/root
```

No **`HOSTNAME`** at all: `env -u HOSTNAME` ran `docker` without it, so `-e HOSTNAME` sent the bare name, and it removed the variable the daemon would have set.

```console runnable
$ docker run --rm -e EMPTY= alpine:3.22 sh -c 'echo "EMPTY=[${EMPTY-unset}] OTHER=[${OTHER-unset}]"'
EMPTY=[] OTHER=[unset]
```

**`EMPTY=[]`** against **`OTHER=[unset]`**: `${VAR-unset}` substitutes only when the variable does not exist. Set-but-empty and unset are different, and programs often treat them differently.

### What a name may be

```console runnable
$ docker run --rm -e =x alpine:3.22 true; echo "exit $?"; docker run --rm -e 'my var=1' -e 1st=2 alpine:3.22 env | grep -v PATH; docker run --rm -e 'my var=1' alpine:3.22 sh -c 'echo "[$1st]"'
invalid argument "=x" for "-e, --env" flag: invalid environment variable: =x

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
exit 125
HOSTNAME=a3f03e987362
my var=1
1st=2
HOME=/root
[st]
```

- **`invalid environment variable: =x`**, exit **125**: the only rule the CLI checks, a non-empty name.
- **`my var=1`** and **`1st=2`**: accepted. "Environment variable names are not validated, and it's up to the application inside the container to validate them" (from the source, `opts/env.go`).
- **`[st]`**: a shell reads `$1st` as `$1` followed by `st`, so it cannot use either variable.

### Expansion happens on your side only

```console runnable
$ docker run --rm -e 'U=$HOME/x' alpine:3.22 sh -c 'echo "$U"'; HOST=example; docker run --rm -e U=$HOST/x alpine:3.22 printenv U
$HOME/x
example/x
```

- **`$HOME/x`**: in single quotes, your shell sends the text `$HOME/x`, and it stays that. `echo "$U"` in the container expands `$U` once, not the `$HOME` inside it.
- **`example/x`**: unquoted, your shell expanded `$HOST` before `docker` ran.

```quiz
id: e-passthrough
question: "Your shell has `DB_HOST=db.internal` exported, and `LOG_LEVEL` is not set. The image sets `ENV LOG_LEVEL=warn`. What does `docker run --rm -e DB_HOST -e LOG_LEVEL myapp env` show for the two?"
options:
  - text: "`DB_HOST=db.internal` and `LOG_LEVEL=warn`"
    why: "A bare `LOG_LEVEL` reaches the daemon and removes the image's value."
  - text: "`DB_HOST=db.internal`, and no `LOG_LEVEL` at all"
    correct: true
  - text: "`DB_HOST=` and `LOG_LEVEL=`, both empty"
    why: "The CLI copies the shell's value; an unset one is not turned into an empty string."
  - text: An error about a missing value
    why: "Only an empty name is an error."
explain: "`DB_HOST` is found in the shell and sent as `DB_HOST=db.internal`. `LOG_LEVEL` is not, so the CLI sends the bare name, and the daemon treats a name without `=` as unset, removing the image's `LOG_LEVEL=warn`, as `-e NJS_VERSION` did."
```

## --env-file: many variables from a file

"This file should use the syntax <variable>=value (which sets the variable to the given value) or <variable> (which takes the value from the local environment), and # for comments" (from the docs). The CLI's parser:

```go
		// trim the line from all leading whitespace first. trailing whitespace
		// is part of the value, and is kept unmodified.
		line := strings.TrimLeftFunc(string(scannedBytes), unicode.IsSpace)

		if len(line) == 0 || line[0] == '#' {
			// skip empty lines and comments (lines starting with '#')
			continue
		}

		key, _, hasValue := strings.Cut(line, "=")
		if len(key) == 0 {
			return []string{}, fmt.Errorf("no variable name on line '%s'", line)
		}

		// leading whitespace was already removed from the line, but
		// variables are not allowed to contain whitespace or have
		// trailing whitespace.
		if strings.ContainsAny(key, whiteSpaces) {
			return []string{}, fmt.Errorf("variable '%s' contains whitespaces", key)
		}
```

(from the source, `docker/cli` `pkg/kvfile/kvfile.go`). Its package comment adds: "no interpolation, substitution or escaping is supported, and quotes are considered part of the key or value. Whitespace in values (including leading and trailing) is preserved."

A file that tries every rule (`cat -A` marks each line's end with `$`):

```console runnable
$ cat -A /home/learner/lab/m02/demo.env
# app settings$
APP_PORT=8000$
$
   APP_DEBUG=false$
NAME="web app"$
URL=http://$HOST/$
NOTE=keep # this too$
TRAILING=yes   $
today$
not_set_here$
```

```console runnable
$ export today=Sunday; docker run --rm --env-file /home/learner/lab/m02/demo.env alpine:3.22 env | cat -A
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin$
HOSTNAME=358462b59f2d$
APP_PORT=8000$
APP_DEBUG=false$
NAME="web app"$
URL=http://$HOST/$
NOTE=keep # this too$
TRAILING=yes   $
today=Sunday$
HOME=/root$
```

- The comment and the empty line: skipped.
- **`APP_DEBUG=false`**: the leading spaces were trimmed.
- **`NAME="web app"`**: the quote marks are part of the value.
- **`URL=http://$HOST/`**: not expanded.
- **`NOTE=keep # this too`**: "a # appearing anywhere else in a line is treated as part of the variable value" (from the docs).
- **`TRAILING=yes   $`**: the trailing spaces are kept.
- **`today=Sunday`**: a bare name, looked up in the shell. **`not_set_here`** was not found, so it was left out, unlike `-e not_set_here`.

```warning The file is not a shell script
A file written for `source` in a shell (`NAME="web app"`, `export X=1`, `$VAR`) gives different values with `--env-file`. `export X=1` even fails: `export X` contains whitespace.
```

### Errors

```console runnable
$ docker run --rm --env-file /home/learner/lab/m02/spaces.env alpine:3.22 true; echo "exit $?"; docker run --rm --env-file /home/learner/lab/m02/noname.env alpine:3.22 true; echo "exit $?"; docker run --rm --env-file /home/learner/lab/m02/nosuch.env alpine:3.22 true; echo "exit $?"
docker: --env-file: invalid env file (/home/learner/lab/m02/spaces.env): variable 'APP_PORT ' contains whitespaces

Run 'docker run --help' for more information
exit 125
docker: --env-file: invalid env file (/home/learner/lab/m02/noname.env): no variable name on line '=8000'

Run 'docker run --help' for more information
exit 125
docker: --env-file: open /home/learner/lab/m02/nosuch.env: no such file or directory

Run 'docker run --help' for more information
exit 125
```

- **`variable 'APP_PORT ' contains whitespaces`**: `APP_PORT = 8000` has a space before `=`.
- **`no variable name on line '=8000'`**.
- **`open …: no such file or directory`**.
- All three exit **125**, before anything reaches the daemon.

## Which value wins

```diagram env-precedence
```

```console runnable
$ docker run --rm --env-file /home/learner/lab/m02/a.env --env-file /home/learner/lab/m02/b.env alpine:3.22 sh -c 'echo $LEVEL $COLOR'; docker run --rm -e COLOR=green --env-file /home/learner/lab/m02/a.env --env-file /home/learner/lab/m02/b.env alpine:3.22 sh -c 'echo $LEVEL $COLOR'
warn blue
warn green
```

- **`warn blue`**: `a.env` sets `LEVEL` twice and `COLOR=red`; `b.env`, loaded later, sets `COLOR=blue`. The last one wins.
- **`warn green`**: `-e COLOR=green` beats both files, though it comes first on the line.

How that happens:

```console runnable
$ docker run --name e2 -e COLOR=green --env-file /home/learner/lab/m02/a.env --env-file /home/learner/lab/m02/b.env alpine:3.22 true; docker inspect -f '{{json .Config.Env}}' e2
["LEVEL=info","LEVEL=warn","COLOR=red","COLOR=blue","COLOR=green","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

**`["LEVEL=info","LEVEL=warn","COLOR=red","COLOR=blue","COLOR=green","PATH=…"]`**: the CLI sends every file's lines first, then the `-e` values, in that order, duplicates included. The image's `PATH` comes last, because no one set it.

```console runnable
$ docker run -d --name dup -e COLOR=green --env-file /home/learner/lab/m02/a.env --env-file /home/learner/lab/m02/b.env alpine:3.22 sleep 1d > /dev/null; id=$(docker inspect -f '{{.Id}}' dup); sudo jq -c .process.env /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","HOSTNAME=8ff1476d9977","LEVEL=info","LEVEL=warn","COLOR=red","COLOR=blue","COLOR=green"]
```

The OCI spec gets the same list, with `PATH` and `HOSTNAME` in front: still every duplicate.

```console runnable
$ docker exec dup sh -c "tr '\\0' '\\n' < /proc/1/environ"
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=8ff1476d9977
LEVEL=warn
COLOR=green
HOME=/root
```

**`LEVEL=warn`**, **`COLOR=green`**: runc "removes any duplicates (keeping only the last value for each key)" (from the source, `libcontainer/env.go`), and adds **`HOME=/root`**.

### Overriding an image's variable

```console runnable
$ docker run --rm -e NGINX_VERSION=custom nginx:alpine sh -c 'printenv NGINX_VERSION; nginx -v'
custom
nginx version: nginx/1.31.6
```

**`custom`**, but **`nginx version: nginx/1.31.6`**: the variable changed, the binary did not. Images use such variables for information, or for their entrypoint scripts ([[writing-dockerfiles]]).

```quiz
id: env-wins
question: "`app.env` contains `LOG_LEVEL=info`. The image sets `ENV LOG_LEVEL=warn`. You run `docker run -e LOG_LEVEL=debug --env-file app.env myapp`. What is `LOG_LEVEL` in the container?"
options:
  - text: "`warn`"
    why: "The image's value is only used when nothing else sets the name."
  - text: "`info`, because `--env-file` comes later on the line"
    why: "The CLI always puts the files' lines first and the `-e` values after them, wherever the flags appear."
  - text: "`debug`"
    correct: true
  - text: It depends on the order the image reads them
    why: "The order is fixed by the CLI and runc, not by the image."
explain: "The CLI sends `LOG_LEVEL=info` then `LOG_LEVEL=debug`; the daemon adds the image's `LOG_LEVEL=warn` only if the name is not set at all; runc keeps the last duplicate."
```

## Looking at a container's environment

```console runnable
$ docker run -d --name env-look -e APP_MODE=staging -e DB_PASSWORD=labpass alpine:3.22 sleep 1d > /dev/null; docker inspect -f '{{json .Config.Env}}' env-look; docker exec env-look printenv APP_MODE
["APP_MODE=staging","DB_PASSWORD=labpass","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
staging
```

- **`.Config.Env`**: what the container was created with, `DB_PASSWORD=labpass` included.
- **`staging`**: `docker exec` runs a new process with the container's environment.

```console runnable
$ docker exec -e APP_MODE=test env-look printenv APP_MODE; docker exec --env-file /home/learner/lab/m02/b.env env-look printenv COLOR; docker exec env-look printenv APP_MODE COLOR; echo "exit $?"
test
blue
staging
exit 1
```

- **`test`**: `docker exec -e` sets a variable for that one process.
- **`blue`**: `docker exec --env-file` too.
- **`staging`**, and **`exit 1`**: the container's own environment did not change, and has no `COLOR`.

### Fixed at creation

```console runnable
$ docker restart -t 0 env-look > /dev/null; docker exec env-look printenv APP_MODE; docker update --env APP_MODE=prod env-look; echo "exit $?"
staging
unknown flag: --env

Usage:  docker update [OPTIONS] CONTAINER [CONTAINER...]

Run 'docker update --help' for more information
exit 125
```

- **`staging`** after a restart: the environment is part of the container's configuration.
- **`unknown flag: --env`**, exit **125**: `docker update` cannot change it. To use a new value, remove the container and create it again.

### Who can read it

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' env-look); sudo cat /proc/$pid/environ | tr '\0' '\n'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=f51b6d8b81a7
APP_MODE=staging
DB_PASSWORD=labpass
HOME=/root
```

From the node: root, who can read any process's `/proc/<pid>/environ` (hence `sudo`), or anyone who can run `docker inspect`, sees **`DB_PASSWORD=labpass`** in plain text.

```console runnable
$ docker exec env-look sh -c 'sh -c "printenv DB_PASSWORD"; env -u DB_PASSWORD printenv DB_PASSWORD; echo "exit $?"'
labpass
exit 1
```

- **`labpass`**: a child process inherits it.
- **`exit 1`**: `env -u` starts a child without it.

```warning Environment variables are not secret
They show up in `docker inspect`, in `/proc`, in every child process, and often in crash reports and debug pages. Keep passwords and keys out of them where you can: [[security]] and [[compose]] mount secrets as files instead.
```

```quiz
id: env-change
question: A running container was started with `-e FEATURE_X=off`. How do you turn the feature on for that container's main process?
options:
  - text: "`docker exec -e FEATURE_X=on NAME`"
    why: "That sets it for the new process `exec` starts, as `test` showed, not for the main process."
  - text: "`docker update --env FEATURE_X=on NAME`"
    why: "`docker update` has no `--env` flag: `unknown flag: --env`."
  - text: Remove the container and create a new one with `-e FEATURE_X=on`
    correct: true
  - text: "`docker restart NAME` after exporting `FEATURE_X=on` in your shell"
    why: "The values were fixed at creation; `staging` survived the restart."
explain: "The environment is part of the container's configuration, written once at creation."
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

```mistakes Common mistakes
- **Spaces around `=` in an env file.** Docker refuses the file: `contains whitespaces`.
- **Quotes in an env file.** They become part of the value.
- **Expecting `${VAR}` to expand in an env file.** Nothing is expanded; the text is kept.
- **Expecting `-e KEY` to fail when `KEY` is unset.** It is sent as a bare name, which removes any value the image set.
- **Changing a variable with `docker exec -e`.** Only that one process sees it.
- **Putting secrets in `-e`.** They are visible to anyone with access to the Docker daemon, or to `/proc` on the host.
```

## Practice

```task
id: envdemo
title: Mix a file and a flag
goal: |
  Create `~/lab/m02/app.env` containing `APP_PORT=8000` and `APP_DEBUG=false`. Then run `alpine:3.22` in the background as `envdemo`, running `sleep 1d`, with `APP_MODE=production` set on the command line and the rest loaded from the file.
hints:
  - "`mkdir -p ~/lab/m02` first if the folder does not exist."
  - "Use `-e` for `APP_MODE` and `--env-file` for the file."
checks:
  - name: envdemo is running
    run: docker inspect -f '{{.State.Running}}' envdemo
    expect: "true"
  - name: APP_MODE, APP_PORT and APP_DEBUG are set
    run: docker exec envdemo printenv APP_MODE APP_PORT APP_DEBUG
    match: '^production\n8000\nfalse$'
  - name: The values came from the file
    run: grep -qx 'APP_PORT=8000' /home/learner/lab/m02/app.env && grep -qx 'APP_DEBUG=false' /home/learner/lab/m02/app.env && echo file-ok
    expect: file-ok
solution: |
  mkdir -p /home/learner/lab/m02
  printf 'APP_PORT=8000\nAPP_DEBUG=false\n' > /home/learner/lab/m02/app.env
  docker run -d --name envdemo -e APP_MODE=production --env-file /home/learner/lab/m02/app.env alpine:3.22 sleep 1d
```

```task
id: env-unset
title: Remove a variable from the image
goal: "The `nginx:alpine` image sets `NJS_VERSION`. Run a container named `envunset` from it that runs `env` instead of the web server, in which `NJS_VERSION` does not exist at all (not even empty), while `NGINX_VERSION` is still there. Keep the container after it exits."
hints:
  - "A bare `-e NAME`, with `NAME` unset in the shell that runs `docker`, removes the variable."
  - "`env -u NJS_VERSION docker run …` makes sure your shell does not have it."
checks:
  - name: envunset has no NJS_VERSION
    run: docker logs envunset | grep -c '^NJS_VERSION=' || true
    expect: "0"
  - name: NGINX_VERSION is still set
    run: docker logs envunset | grep '^NGINX_VERSION='
    match: 'NGINX_VERSION=\d+\.\d+\.\d+'
  - name: The variable was unset on the command line
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' envunset | grep -x 'NJS_VERSION'
    expect: NJS_VERSION
solution: env -u NJS_VERSION docker run --name envunset -e NJS_VERSION nginx:alpine env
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
file: /home/learner/lab/m02/web.env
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
    run: docker run --rm --env-file /home/learner/lab/m02/web.env alpine:3.22 true && echo accepted
    expect: accepted
  - name: APP_NAME is switchyard web, without quotes
    run: docker run --rm --env-file /home/learner/lab/m02/web.env alpine:3.22 printenv APP_NAME
    expect: switchyard web
  - name: APP_PORT and LOG_LEVEL are set
    run: docker run --rm --env-file /home/learner/lab/m02/web.env alpine:3.22 sh -c 'echo "$APP_PORT $LOG_LEVEL"'
    expect: 8080 info
  - name: FEATURE_BETA is set and empty
    run: docker run --rm --env-file /home/learner/lab/m02/web.env alpine:3.22 sh -c 'if [ "${FEATURE_BETA+set}" = set ] && [ -z "$FEATURE_BETA" ]; then echo empty; else echo "missing or not empty"; fi'
    expect: empty
solution: |
  # web app settings
  APP_NAME=switchyard web
  APP_PORT=8080
  LOG_LEVEL=info
  FEATURE_BETA=
```
