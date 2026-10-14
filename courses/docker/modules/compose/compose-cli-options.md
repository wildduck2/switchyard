---
id: compose-cli-options
title: Compose's global options and variables
summary: "Every `docker compose` command takes the same global options, written before the command, and reads the same `COMPOSE_*` variables. This lesson runs each of them with real output: how Compose finds its file (the search up the folder tree, the four file names, `-f -`, `--project-directory`, `COMPOSE_FILE` and `COMPOSE_PATH_SEPARATOR`); Compose files from a git repository, with refs, sub-folders and the cache; `--env-file`, `COMPOSE_ENV_FILES`, `COMPOSE_DISABLE_ENV_FILE` and which `COMPOSE_*` keys work from `.env`; `--progress`, `--ansi`, `NO_COLOR` and `COMPOSE_STATUS_STDOUT`; `--parallel` and what it limits; `--dry-run`; orphan containers and their two variables; `--all-resources`; `--compatibility`; the menu; the variables that do nothing in this version; and how Compose picks the daemon."
minutes: 45
objectives:
  - Predict which Compose file, project folder, project name and `.env` file a command uses, from the flags, the variables and the current folder
  - Load a Compose file from a git repository at a branch, tag, commit or sub-folder, and find its cached copy
  - Choose environment files with `--env-file`, `COMPOSE_ENV_FILES` and `COMPOSE_DISABLE_ENV_FILE`, and know which `COMPOSE_*` keys work from `.env`
  - Control Compose's output with `--progress`, `--ansi`, `NO_COLOR` and `COMPOSE_STATUS_STDOUT`, and its concurrency with `--parallel`
  - Use `--dry-run`, `--all-resources`, `--compatibility` and the orphan variables, and know what each one changes and what it does not
sources:
  - title: docker compose (command reference)
    url: https://docs.docker.com/reference/cli/docker/compose/
  - title: Configure pre-defined environment variables in Docker Compose
    url: https://docs.docker.com/compose/how-tos/environment-variables/envvars/
  - title: Set environment variables within your container's environment
    url: https://docs.docker.com/compose/how-tos/environment-variables/set-environment-variables/
  - title: Use multiple Compose files
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/
  - title: Specify a project name
    url: https://docs.docker.com/compose/how-tos/project-name/
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/cmd/compose
    kind: tool
    note: "compose.go (every global flag, the `COMPOSE_*` constants, the progress and ANSI choice and the `.env` export loop), up.go and down.go (the orphan variables), and pkg/remote/git.go (the git loader). Quoted here from v5.5.1."
  - title: compose-go loader
    url: https://github.com/compose-spec/compose-go/tree/main/loader
    kind: tool
    note: "The library that finds, reads and merges the files. convertVolumePath is where `COMPOSE_CONVERT_WINDOWS_PATHS` is applied."
  - title: Docker CLI environment variables
    url: https://docs.docker.com/reference/cli/docker/#environment-variables
    kind: reference
    note: "`DOCKER_HOST`, `DOCKER_CONTEXT` and the other variables Compose inherits from the Docker CLI."
  - title: NO_COLOR
    url: https://no-color.org/
    kind: reference
    note: "The convention Compose follows: a non-empty `NO_COLOR` turns colour off."
---

Every `docker compose` command, from `up` to `version`, takes the same global options. They go between `compose` and the command:

```console runnable
$ docker compose --help
…
Options:
      --all-resources              Include all resources, even those not
                                   used by services
      --ansi string                Control when to print ANSI control
                                   characters ("never"|"always"|"auto")
                                   (default "auto")
      --compatibility              Run compose in backward compatibility mode
      --dry-run                    Execute command in dry run mode
      --env-file stringArray       Specify an alternate environment file
  -f, --file stringArray           Compose configuration files
      --parallel int               Control max parallelism, -1 for
                                   unlimited (default -1)
      --profile stringArray        Specify a profile to enable
      --progress string            Set type of progress output (auto,
                                   tty, plain, json, quiet)
      --project-directory string   Specify an alternate working directory
                                   (default: the path of the, first
                                   specified, Compose file)
  -p, --project-name string        Project name
…
```

Most of them have a `COMPOSE_*` variable that does the same job when the flag is absent. The earlier lessons used `-p` and `COMPOSE_PROJECT_NAME` (in *Projects and instances*), `--profile`, `COMPOSE_PROFILES`, `-f` and `COMPOSE_FILE` (in *Profiles and multiple files*) and `--env-file` once (in *Environment and interpolation*). This lesson covers the rest. Everything below was run with Compose v5.5.1 and the Docker 29.8.1 CLI, in folders under `~/lab/m08/opts`.

```diagram compose-option-sources
A flag wins over the variable of the same name, a variable set in the shell wins over the same key in .env, and the defaults come last: the first Compose file found by the search up the folder tree, and the project folder's name.
```

## Which file Compose reads

### The search up the folder tree

With no `-f` and no `COMPOSE_FILE`, Compose looks for a Compose file in the current folder, then in its parent, and so on up to `/`. `~/lab/m08/opts/find` has this `compose.yaml`:

```yaml
services:
  web:
    image: busybox:1.37
    volumes:
      - ./site:/srv
```

Run `config` two folders below it:

```console runnable
$ pwd
/home/learner/lab/m08/opts/find/sub/deeper
$ docker compose config
name: find
services:
  web:
    image: busybox:1.37
    networks:
      default: null
    volumes:
      - type: bind
        source: /home/learner/lab/m08/opts/find/site
        target: /srv
        bind: {}
networks:
  default:
    name: find_default
```

- **`name: find`**: the project is named after the folder that holds the file, not the current folder `deeper`.
- **`source: ~/lab/m08/opts/find/site`**: `./site` is relative to the file's folder too. That folder is the *project directory*, and everything relative in the file is resolved from it.

So `docker compose ps`, `logs` or `down` work from any sub-folder of a project.

### Four file names, one winner

Compose accepts four names. With several of them in one folder, it warns and picks one. Each step below adds a file whose only service is named after the file:

```console runnable
$ docker compose config --services
old-yml
$ docker compose config --services
time="2026-09-30T03:14:54Z" level=warning msg="Found multiple config files with supported names: /home/learner/lab/m08/opts/names/docker-compose.yml, /home/learner/lab/m08/opts/names/docker-compose.yaml"
time="2026-09-30T03:14:54Z" level=warning msg="Using /home/learner/lab/m08/opts/names/docker-compose.yml"
old-yml
$ docker compose config --services
time="2026-09-30T03:14:54Z" level=warning msg="Found multiple config files with supported names: /home/learner/lab/m08/opts/names/compose.yml, /home/learner/lab/m08/opts/names/docker-compose.yml, /home/learner/lab/m08/opts/names/docker-compose.yaml"
time="2026-09-30T03:14:54Z" level=warning msg="Using /home/learner/lab/m08/opts/names/compose.yml"
new-yml
$ docker compose config --services
time="2026-09-30T03:14:54Z" level=warning msg="Found multiple config files with supported names: /home/learner/lab/m08/opts/names/compose.yaml, /home/learner/lab/m08/opts/names/compose.yml, /home/learner/lab/m08/opts/names/docker-compose.yml, /home/learner/lab/m08/opts/names/docker-compose.yaml"
time="2026-09-30T03:14:54Z" level=warning msg="Using /home/learner/lab/m08/opts/names/compose.yaml"
new-yaml
$ ls
compose.yaml
compose.yml
docker-compose.yaml
docker-compose.yml
```

The order is `compose.yaml`, `compose.yml`, `docker-compose.yml`, `docker-compose.yaml`. The warning lists every match in that order and the file used is the first one. Note the last two: for the old name, `.yml` wins over `.yaml`. The warning goes to stderr, so `config --services` still prints only the services on stdout.

Override files have their own four names, and they are picked separately. In `~/lab/m08/opts/mix` the main file is `docker-compose.yml`, and there are two override files:

```console runnable
$ docker compose config
time="2026-09-30T03:14:54Z" level=warning msg="Found multiple override files with supported names: /home/learner/lab/m08/opts/mix/compose.override.yaml, /home/learner/lab/m08/opts/mix/docker-compose.override.yml"
time="2026-09-30T03:14:54Z" level=warning msg="Using /home/learner/lab/m08/opts/mix/compose.override.yaml"
name: mix
services:
  web:
    environment:
      FROM: compose.override.yaml
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: mix_default
```

`compose.override.yaml` was merged although the main file has the old name. `docker-compose.override.yml` was skipped: only its `OLD` variable would have come from it, and it is not in the output.

```quiz
id: file-name-winner
question: "A folder holds `docker-compose.yaml`, `docker-compose.yml` and `compose.yml`. Which one does `docker compose up` read?"
options:
  - text: "`compose.yml`, after a warning that lists all three"
    correct: true
  - "`docker-compose.yaml`, the newest-looking name"
  - "`docker-compose.yml`, because `.yml` wins over `.yaml`"
  - "None: Compose refuses to choose and exits with an error"
explain: "The order is `compose.yaml`, `compose.yml`, `docker-compose.yml`, `docker-compose.yaml`, and the first match wins. `.yml` beats `.yaml` only between the two old names."
```

### No file at all

In a folder with no Compose file in it or above it:

```console runnable
$ docker compose config; echo "exit $?"
no configuration file provided: not found
exit 1
$ docker compose ps; echo "exit $?"
no configuration file provided: not found
exit 1
$ docker compose ls >/dev/null; echo "exit $?"
exit 0
```

Commands that work on one project need a file, or `-p` with the name of a project that already has containers (shown in *Projects and instances*). `ls` lists every project, so it needs neither.

### A file from stdin: `-f -`

`-` as the file name reads the Compose file from standard input:

```console runnable
$ cat ../find/compose.yaml | docker compose -f - config
name: stdin
services:
  web:
    image: busybox:1.37
    networks:
      default: null
    volumes:
      - type: bind
        source: /home/learner/lab/m08/opts/stdin/site
        target: /srv
        bind: {}
networks:
  default:
    name: stdin_default
$ docker compose -f - config --services < ../find/compose.yaml
web
$ docker compose -f - config < /dev/null; echo "exit $?"
empty compose file
exit 1
```

It is the same file as in `find`, but a file read from stdin has no folder. So the current folder, `~/lab/m08/opts/stdin`, becomes the project directory: it names the project `stdin`, and `./site` now points into it. The reference says the same (from the reference): "When stdin is used all paths in the configuration are relative to the current working directory."

### `--project-directory`

`~/lab/m08/opts/pd` has two sub-folders:

- `files/compose.yaml` uses `image: busybox:${TAG:-none}` and the bind mount `./site:/srv`;
- `files/.env` sets `TAG=from-files`, and `work/.env` sets `TAG=from-work`.

From `pd`, with `-f` and then with `--project-directory` added:

```console runnable
$ docker compose -f files/compose.yaml config
name: files
services:
  web:
    image: busybox:from-files
    networks:
      default: null
    volumes:
      - type: bind
        source: /home/learner/lab/m08/opts/pd/files/site
        target: /srv
        bind: {}
networks:
  default:
    name: files_default
$ docker compose -f files/compose.yaml --project-directory work config
name: work
services:
  web:
    image: busybox:from-work
    networks:
      default: null
    volumes:
      - type: bind
        source: /home/learner/lab/m08/opts/pd/work/site
        target: /srv
        bind: {}
networks:
  default:
    name: work_default
```

`--project-directory` moves three things together: the project name (`work`), the base of relative paths (`work/site`) and the `.env` file that is read (`TAG` is now `from-work`). The file itself stays `files/compose.yaml`.

Without `-f`, the flag also tells Compose where to look for the file, but not in the way you might expect:

```console runnable
$ docker compose --project-directory files config
name: files
services:
  web:
    image: busybox:from-files
…
$ docker compose --project-directory work config; echo "exit $?"
no configuration file provided: not found
exit 1
```

The first worked: the search looked in `files`. The second failed: `work` has no Compose file, and neither have `pd` and the folders above it. Now put a `compose.yaml` with one service, `here`, in `pd`, and run the second command again:

```console runnable
$ docker compose --project-directory work config --services
here
$ docker compose --project-directory work config | head -1
name: work
```

The search starts in the project directory, `work`, and goes up from there: `pd` is its parent, so `pd/compose.yaml` was found. The project is still named `work`, because the flag sets the name, not the file. This is the loop in compose-go (v2.15.0, the version inside Compose v5.5.1), with `GetWorkingDir` returning `--project-directory` when it is set (from the source):

```go
func WithDefaultConfigPath(o *ProjectOptions) error {
	if len(o.ConfigPaths) > 0 {
		return nil
	}
	pwd, err := o.GetWorkingDir()
	if err != nil {
		return err
	}
	for {
		candidates := findFiles(DefaultFileNames, pwd)
		if len(candidates) > 0 {
			winner := candidates[0]
…
			overrides := findFiles(DefaultOverrideFileNames, pwd)
…
			return nil
		}
		parent := filepath.Dir(pwd)
		if parent == pwd {
			// no config file found, but that's not a blocker if caller only needs project name
			return nil
		}
		pwd = parent
	}
}
```

- `len(o.ConfigPaths) > 0`: with `-f` or `COMPOSE_FILE`, there is no search at all.
- `candidates[0]`: `DefaultFileNames` is `compose.yaml`, `compose.yml`, `docker-compose.yml`, `docker-compose.yaml`, in that order, which is the order seen above.
- `findFiles(DefaultOverrideFileNames, pwd)`: the override file is looked for in the same folder as the main file, whatever the main file's name.
- `parent == pwd`: only `/` is its own parent, so the search always ends at the root.

Changing folder instead of passing the flag gives a different result, because `-f` still sets the project directory:

```console runnable
$ cd work && docker compose -f ../files/compose.yaml config | grep image
    image: busybox:from-files
$ docker compose --workdir work -f files/compose.yaml config | head -3
option '--workdir' is DEPRECATED at root level! Please use '--project-directory' instead.
name: work
services:
  web:
```

From `work`, the file's folder `files` is the project directory, so `files/.env` is read and `work/.env` is not. `--workdir` is the old name of `--project-directory`: it still works, hidden from the help, and prints a warning on stderr. The warning is wrapped in the colour codes for red (`ESC[31m` … `ESC[0m`) even here, where stderr is not a terminal, so a log file gets the raw codes.

```quiz
id: project-directory-search
question: "`/srv/compose.yaml` exists, and `/srv/work` holds no Compose file. What does `docker compose --project-directory /srv/work config` print as the project name?"
options:
  - text: "`work`: the search starts in `/srv/work`, finds `/srv/compose.yaml` one level up, and the flag still names the project"
    correct: true
  - "Nothing: it fails with `no configuration file provided: not found`, because the search stays in the project directory"
  - "`srv`: the project is named after the folder where the file was found"
  - "The current folder's name: `--project-directory` only matters together with `-f`"
explain: "Without `-f`, the search starts at the project directory and goes up to `/`. `--project-directory` sets the name, the base of relative paths and the `.env` read, whichever file the search finds."
```

### Which `.env` file

With `-f` or `--project-directory`, only the project directory's `.env` is read, as above. Without them, there can be two. `~/lab/m08/opts/dotfind` has a `compose.yaml` that uses `${TAG}` and `${ONLY_CWD}`, and a `.env`; its sub-folder `sub` has another `.env`:

```console runnable
$ cat .env ../.env
TAG=from-cwd
ONLY_CWD=yes
COMPOSE_PROJECT_NAME=fromcwd
TAG=from-project
$ docker compose config
name: fromcwd
services:
  web:
    environment:
      ONLY_CWD: 'yes'
    image: busybox:from-cwd
    networks:
      default: null
networks:
  default:
    name: fromcwd_default
```

The file was found one folder up, but every value came from `sub/.env`, the one in the current folder, including the project name. Rename `sub/.env` away, and the project's own `.env` is used:

```console runnable
$ mv .env cwd.env; docker compose config | grep -E "^name|image|ONLY"
name: dotfind
      ONLY_CWD: unset
    image: busybox:from-project
```

Put it back, add `ONLY_PROJECT=yes` to the project's `.env` only, and use it in the file:

```console runnable
$ mv cwd.env .env; printf "ONLY_PROJECT=yes\n" >> ../.env; sed -i "s/ONLY_CWD: /ONLY_PROJECT: \${ONLY_PROJECT:-unset}\n      ONLY_CWD: /" ../compose.yaml; cat ../compose.yaml; docker compose config | grep -E "^name|image|ONLY"
services:
  web:
    image: busybox:${TAG:-none}
    environment:
      ONLY_PROJECT: ${ONLY_PROJECT:-unset}
      ONLY_CWD: ${ONLY_CWD:-unset}
name: fromcwd
      ONLY_CWD: 'yes'
      ONLY_PROJECT: 'yes'
    image: busybox:from-cwd
```

Both files were read. `TAG` is in both, and the current folder's value won; `ONLY_PROJECT` is only in the project's file, and it was added. The reason is the order of the options Compose builds before it loads anything: it reads `.env` once before the Compose file is known, when the only folder it has is the current one, and once more after the file is found, from the project directory, and a key already set is not replaced. This is the list, from Compose's `compose.go` (from the source):

```go
	opts := []cli.ProjectOptionsFn{
		cli.WithWorkingDirectory(o.ProjectDir),
		// First apply os.Environment, always win
		cli.WithOsEnv,
	}
…
	opts = append(opts,
		// Load PWD/.env if present and no explicit --env-file has been set
		cli.WithEnvFiles(o.EnvFiles...),
		// read dot env file to populate project environment
		cli.WithDotEnv,
		// get compose file path set by COMPOSE_FILE
		cli.WithConfigFileEnv,
		// if none was selected, get default compose.yaml file from current dir or parent folder
		cli.WithDefaultConfigPath,
		// .. and then, a project directory != PWD maybe has been set so let's load .env file
		cli.WithEnvFiles(o.EnvFiles...), //nolint:gocritic // intentionally applying cli.WithEnvFiles twice.
		cli.WithDotEnv,                  //nolint:gocritic // intentionally applying cli.WithDotEnv twice.
		// eventually COMPOSE_PROFILES should have been set
		cli.WithDefaultProfiles(o.Profiles...),
		cli.WithName(o.ProjectName),
	)
```

- `cli.WithOsEnv` comes first, so the shell's variables beat both `.env` files.
- The first `cli.WithDotEnv` runs before `cli.WithConfigFileEnv` and `cli.WithDefaultConfigPath` have chosen a file. With no `-f` and no `--project-directory`, the only folder known then is the current one.
- The second pair runs after the file is chosen, from the project directory. `WithDotEnv` adds the file's keys with compose-go's `Mapping.Merge`, which skips every key that is already set.

`COMPOSE_FILE` behaves like the search: in `~/lab/m08/opts/dotb`, `.env` sets `COMPOSE_FILE=conf/compose.yaml` and `TAG=from-cwd`, and `conf/.env` sets `TAG=from-conf` and `ONLY_CONF=yes`:

```console runnable
$ printf "ONLY_CONF=yes\n" >> conf/.env; printf "services:\n  web:\n    image: busybox:\${TAG:-none}\n    environment:\n      ONLY_CONF: \${ONLY_CONF:-unset}\n" > conf/compose.yaml; docker compose config | grep -E "^name|image|ONLY"
name: conf
      ONLY_CONF: 'yes'
    image: busybox:from-cwd
$ rm .env; COMPOSE_FILE=conf/compose.yaml docker compose config | grep -E "^name|image|ONLY"
name: conf
      ONLY_CONF: 'yes'
    image: busybox:from-conf
```

The project is `conf`, named after the file's folder. With the current folder's `.env` in place, its `TAG` wins; without it, `conf/.env` gives `from-conf`, and `ONLY_CONF` comes from `conf/.env` both times.

| How the file is chosen | `.env` files read |
| --- | --- |
| `-f`, or `--project-directory` | only the project directory's |
| the search, or `COMPOSE_FILE` | the current folder's first, then the project directory's for the keys still unset |
| `--env-file`, `COMPOSE_ENV_FILES` or `COMPOSE_DISABLE_ENV_FILE` | see *Environment files* below |

```quiz
id: which-dotenv
question: "`/app/compose.yaml` uses `${TAG}` and `${MODE}`. `/app/.env` sets `TAG=1` and `MODE=prod`; `/app/sub/.env` sets only `TAG=2`. In `/app/sub`, `docker compose config`, with no flags, uses which values?"
options:
  - text: "`TAG=2` and `MODE=prod`: the current folder's `.env` is read first, then the project's for the keys still unset"
    correct: true
  - "`TAG=1` and `MODE=prod`: only the project directory's `.env` is read"
  - "`TAG=2` and no `MODE`: only the current folder's `.env` is read"
  - "It fails, because two `.env` files set `TAG`"
explain: "Compose reads `.env` once before it knows which file it uses (from the current folder) and once after (from the project directory), and never replaces a key already set. With `-f ../compose.yaml`, only `/app/.env` would be read."
```

### `COMPOSE_FILE` and `COMPOSE_PATH_SEPARATOR`

`COMPOSE_FILE` lists files like repeated `-f` flags, separated by `:` on Linux and macOS and by `;` on Windows. `~/lab/m08/opts/cf/conf` holds `base.yaml`, with the service `web`, and `extra.yaml`, which adds the variable `EXTRA` to it:

```console runnable
$ COMPOSE_FILE=conf/base.yaml:conf/extra.yaml docker compose config
name: conf
services:
  web:
    environment:
      EXTRA: 'yes'
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: conf_default
```

`COMPOSE_PATH_SEPARATOR` changes the separator, for a list written for Windows. Without it, the whole value is one file name:

```console runnable
$ COMPOSE_PATH_SEPARATOR=';' COMPOSE_FILE='conf/base.yaml;conf/extra.yaml' docker compose config --environment | grep -E '^COMPOSE' ; COMPOSE_PATH_SEPARATOR=';' COMPOSE_FILE='conf/base.yaml;conf/extra.yaml' docker compose config | grep -A1 environment
COMPOSE_FILE=conf/base.yaml;conf/extra.yaml
COMPOSE_PATH_SEPARATOR=;
COMPOSE_PROJECT_NAME=conf
    environment:
      EXTRA: 'yes'
$ COMPOSE_FILE='conf/base.yaml;conf/extra.yaml' docker compose config; echo "exit $?"
compose file "conf/base.yaml;conf/extra.yaml" set by COMPOSE_FILE environment variable is invalid: stat /home/learner/lab/m08/opts/cf/conf/base.yaml;conf/extra.yaml: no such file or directory
exit 1
```

`config --environment` prints the variables Compose uses for interpolation, the whole shell environment included (filtered here with `grep`). It shows one thing the shell did not set: `COMPOSE_PROJECT_NAME=conf`, the name Compose worked out, which a file can use as `${COMPOSE_PROJECT_NAME}`.

Both variables also work from `.env` in the current folder, and `-f` replaces `COMPOSE_FILE` entirely:

```console runnable
$ docker compose config | head -2
name: conf
services:
$ docker compose -f conf/base.yaml config | grep -c EXTRA
0
```

Here `.env` held `COMPOSE_FILE=conf/base.yaml:conf/extra.yaml`. With `-f conf/base.yaml`, `extra.yaml` is not read: `-f` and `COMPOSE_FILE` do not add up.


## Compose files from a git repository

`-f` also takes the address of a git repository. Compose clones it and reads the Compose file inside. To try it without a hosting service, serve a repository from the lab machine with `git daemon`, git's own read-only server on port 9418:

```bash runnable
mkdir -p /home/learner/lab/m08/opts/git/src /home/learner/lab/m08/opts/git/srv
cd /home/learner/lab/m08/opts/git/src
git init -q -b main . ; git config user.email lab@example.com; git config user.name lab
cat > compose.yaml <<'EOF'
services:
  web:
    image: busybox:1.37
    command: ["echo", "from main"]
    env_file: [web.env]
EOF
echo 'GREETING=hello-from-git' > web.env
mkdir -p deploy
cat > deploy/compose.yaml <<'EOF'
services:
  api:
    image: busybox:1.37
    command: ["echo", "from deploy"]
EOF
git add -A; git commit -q -m one; git tag v1
git checkout -q -b next; sed -i 's/from main/from next/' compose.yaml; git commit -qam two; git checkout -q main
git clone -q --bare /home/learner/lab/m08/opts/git/src /home/learner/lab/m08/opts/git/srv/app.git
git daemon --base-path=/home/learner/lab/m08/opts/git/srv --export-all --reuseaddr --listen=127.0.0.1 --detach --pid-file=/home/learner/lab/m08/opts/git/daemon.pid
```

- Ubuntu's `git` package includes `git daemon`, so there is nothing to install first.
- The repository has a `compose.yaml` that reads `web.env`, a second project in `deploy/`, the tag `v1`, and a branch `next` whose file says `from next`.
- `git clone --bare` makes the copy the server shares. `--base-path` maps `git://127.0.0.1/app.git` to `srv/app.git`, `--export-all` serves it without a `git-daemon-export-ok` file, `--listen=127.0.0.1` keeps it off the network, and `--detach` puts it in the background.

```console runnable
$ git ls-remote git://127.0.0.1/app.git
1252a8ece9ca9aaf85bbebaec6c245bb1439eca8	HEAD
1252a8ece9ca9aaf85bbebaec6c245bb1439eca8	refs/heads/main
3bfd14350a4c74b894d95b8992930e88c4075aaf	refs/heads/next
1252a8ece9ca9aaf85bbebaec6c245bb1439eca8	refs/tags/v1
```

### Loading it, and the cache

From an empty folder, `~/lab/m08/opts/git/use`:

```console runnable
$ docker compose -f git://127.0.0.1/app.git config
name: use
services:
  web:
    command:
      - echo
      - from main
    environment:
      GREETING: hello-from-git
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: use_default
$ ls ~/.cache/docker-compose/
1252a8ece9ca9aaf85bbebaec6c245bb1439eca8
$ ls -a ~/.cache/docker-compose/*/
.
..
.git
compose.yaml
deploy
web.env
```

- **`name: use`**: the project is named after the current folder, not the repository.
- **`GREETING: hello-from-git`**: `env_file: [web.env]` was read from the clone, so relative paths in the file point into it.
- **`~/.cache/docker-compose/1252a8ec…`**: the clone, in a folder named after the full commit ID. It is a normal git working copy, with its own `.git`.

This is what the loader does for one address (from the source, `pkg/remote/git.go`):

```go
	local, ok := g.known[path]
	if !ok {
		if ref.Ref == "" {
			ref.Ref = "HEAD" // default branch
		}

		err = g.resolveGitRef(ctx, path, ref)
…
		local = filepath.Join(cache, ref.Ref)
		if _, err := os.Stat(local); os.IsNotExist(err) {
…
			err = g.checkout(ctx, local, ref)
```

- `ref.Ref = "HEAD"`: with no ref in the address, the server's default branch.
- `resolveGitRef` runs `git ls-remote --exit-code <repository> <ref>` and replaces the ref with the commit ID it prints, unless the ref already is a 40-character commit ID.
- `filepath.Join(cache, ref.Ref)`: the cache folder is named after that commit. If it exists, nothing is fetched.
- `checkout` runs `git init`, `git remote add origin`, `git fetch --depth=1 origin <commit>` and `git checkout <commit>`: one commit, no history.

The git commands run with `GIT_TERMINAL_PROMPT=0` and `GIT_SSH_COMMAND="ssh -o ControlMaster=no -o BatchMode=yes"` unless those are already set, so a repository that needs a password fails instead of waiting for one. Private repositories need credentials that work without a prompt: an SSH key in an agent, or a git credential helper.

### Branches, tags, commits and sub-folders

The reference and the source use the same format: `#<ref>` after the address, and `:<path>` after the ref for a sub-folder or a file.

```console runnable
$ docker compose -f git://127.0.0.1/app.git#next config | grep -A2 command
    command:
      - echo
      - from next
$ docker compose -f git://127.0.0.1/app.git#v1 config | grep -A2 command
    command:
      - echo
      - from main
$ docker compose -f git://127.0.0.1/app.git#main:deploy config
name: use
services:
  api:
    command:
      - echo
      - from deploy
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: use_default
$ docker compose -f git://127.0.0.1/app.git#:deploy/compose.yaml config --services
api
```

- `#next` is a branch, `#v1` a tag (the same commit as `main`).
- `#main:deploy` names a folder; Compose looks in it for the four file names, like the search does.
- `#:deploy/compose.yaml` names a file, with an empty ref, which means the default branch.

The reference also shows another form (from the reference): "`docker compose -f https://github.com/user/repo.git@main up`". It does not work in v5.5.1:

```console runnable
$ docker compose -f git://127.0.0.1/app.git@next config; echo "exit $?"
failed to access repository at git://127.0.0.1/app.git@next:
 fatal: remote error: access denied or repository not exported: /app.git@next

exit 1
```

`@next` became part of the repository path, and the server has no repository called `app.git@next`. With `https://`, it is worse: an `https://` address counts as git only when its path ends in `.git`, so `…repo.git@main` is not recognised as git at all. `COMPOSE_EXPERIMENTAL_GIT_REMOTE=false` (below) shows which addresses Compose treats as git without contacting anything: the "disabled" error means *git*, a file error means *a local path*.

```console runnable
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=false docker compose -f https://example.com/x.git@main config; echo "exit $?"
compose file "/home/learner/lab/m08/opts/git/use/https:/example.com/x.git@main" is invalid: open /home/learner/lab/m08/opts/git/use/https:/example.com/x.git@main: no such file or directory
exit 1
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=false docker compose -f "https://example.com/x.git#main" config; echo "exit $?"
git remote resource is disabled by "COMPOSE_EXPERIMENTAL_GIT_REMOTE"
exit 1
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=false docker compose -f git@example.com:user/x.git config; echo "exit $?"
git remote resource is disabled by "COMPOSE_EXPERIMENTAL_GIT_REMOTE"
exit 1
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=false docker compose -f ssh://git@example.com/user/x config; echo "exit $?"
git remote resource is disabled by "COMPOSE_EXPERIMENTAL_GIT_REMOTE"
exit 1
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=false docker compose -f git://example.com/user/x config; echo "exit $?"
git remote resource is disabled by "COMPOSE_EXPERIMENTAL_GIT_REMOTE"
exit 1
$ docker compose -f https://example.com/x config; echo "exit $?"
compose file "/home/learner/lab/m08/opts/git/use/https:/example.com/x" is invalid: open /home/learner/lab/m08/opts/git/use/https:/example.com/x: no such file or directory
exit 1
```

| Address | Git? |
| --- | --- |
| `https://…/x.git`, `https://…/x.git#ref:path` | yes |
| `https://…/x`, `https://…/x.git@ref` | no: read as a local path |
| `git@host:user/x.git` (the SSH short form) | yes |
| `ssh://…` and `git://…`, with or without `.git` | yes |

Compose also accepts `github.com/<user>/<repo>` with no scheme (it gives the same "disabled" error), but writing the full `https://` address is clearer.

Bad refs and paths:

```console runnable
$ docker compose -f git://127.0.0.1/app.git#nope config; echo "exit $?"
repository does not contain ref git://127.0.0.1/app.git#nope, output: "": exit status 2
exit 1
$ docker compose -f "git://127.0.0.1/app.git#main:../x" config; echo "exit $?"
stat /home/learner/.cache/docker-compose/1252a8ece9ca9aaf85bbebaec6c245bb1439eca8/x: no such file or directory
exit 1
$ docker compose -f git://127.0.0.1/missing.git config; echo "exit $?"
failed to access repository at git://127.0.0.1/missing.git:
 fatal: remote error: access denied or repository not exported: /missing.git

exit 1
$ docker compose -f "git://127.0.0.1/app.git#main:../deploy" config --services
api
$ docker compose -f "git://127.0.0.1/app.git#main:/deploy" config --services
api
$ docker compose -f "git://127.0.0.1/app.git#main:deploy/../../.." config --services; echo "exit $?"
web
exit 0
```

- `exit status 2` is `git ls-remote --exit-code` saying the ref does not exist.
- A sub-folder cannot leave the clone. `../x` became `x`, `../deploy` became `deploy`, `/deploy` became `deploy`, and `deploy/../../..` became the top of the clone: the path is cleaned against the clone's root before it is used.

```quiz
id: git-at-ref
question: "`docker compose -f https://example.com/shop.git@main config` fails with `open /home/learner/app/https:/example.com/shop.git@main: no such file or directory`. Why?"
options:
  - text: "An `https://` address is git only when its path ends in `.git`. This one ends in `.git@main`, so Compose read it as a local path; the ref goes after `#`"
    correct: true
  - "Git remote files are off by default and need `COMPOSE_EXPERIMENTAL_GIT_REMOTE=1`"
  - "Compose cannot reach the server, and it reports a network error as a missing file"
  - "The branch `main` does not exist; Compose reports a missing ref as a missing file"
explain: "`#main` names the ref and `#main:path` a folder or a file in it. A local path error means Compose never treated the address as git; a git error would mention the repository or the ref."
```

### Mixing with local files, the switch and the cache folder

A git address is one `-f` among others. In the current folder, `compose.override.yaml` adds `LOCAL: "yes"` to `web`'s `environment`, and it merges into the file from git as usual:

```console runnable
$ docker compose -f git://127.0.0.1/app.git -f compose.override.yaml config | grep -B1 -A3 environment
      - from main
    environment:
      GREETING: hello-from-git
      LOCAL: 'yes'
    image: busybox:1.37
```

`COMPOSE_EXPERIMENTAL_GIT_REMOTE` turns git addresses off, and `XDG_CACHE_HOME` moves the cache:

```console runnable
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=false docker compose -f git://127.0.0.1/app.git config; echo "exit $?"
git remote resource is disabled by "COMPOSE_EXPERIMENTAL_GIT_REMOTE"
exit 1
$ COMPOSE_EXPERIMENTAL_GIT_REMOTE=nope docker compose -f git://127.0.0.1/app.git config; echo "exit $?"
COMPOSE_EXPERIMENTAL_GIT_REMOTE environment variable expects boolean value: strconv.ParseBool: parsing "nope": invalid syntax
exit 1
$ XDG_CACHE_HOME=/home/learner/lab/m08/opts/git/xdg docker compose -f git://127.0.0.1/app.git config --services && ls /home/learner/lab/m08/opts/git/xdg/docker-compose
web
1252a8ece9ca9aaf85bbebaec6c245bb1439eca8
```

- The value goes through Go's `strconv.ParseBool`, which accepts `1`, `t`, `T`, `TRUE`, `true`, `True`, `0`, `f`, `F`, `FALSE`, `false` and `False`. Anything else is an error.
- The variable is not in the docs' list of pre-defined variables. Its OCI twin, `COMPOSE_EXPERIMENTAL_OCI_REMOTE`, is covered in *Compose apps as OCI artifacts*.
- With `XDG_CACHE_HOME` set, the cache is `$XDG_CACHE_HOME/docker-compose`; without it, `~/.cache/docker-compose` on Linux and macOS.
- Git needs to be installed where `docker compose` runs: the loader runs the `git` program.

### Commit IDs, new commits and the cache

```console runnable
$ docker compose -f git://127.0.0.1/app.git#1252a8e config; echo "exit $?"
repository does not contain ref git://127.0.0.1/app.git#1252a8e, output: "": exit status 2
exit 1
$ docker compose -f git://127.0.0.1/app.git#3bfd14350a4c74b894d95b8992930e88c4075aaf config --services; echo "exit $?"
web
exit 0
```

A short commit ID is sent to `git ls-remote` as a ref name, and no ref has that name. The full 40-character ID skips `ls-remote`. Its folder already existed here, from `#next`, so nothing was fetched.

Now change `compose.yaml` in `src` (the command prints `second`, and a bind mount `./site:/srv` is added), commit, and push to the server's copy with `git push -q ~/lab/m08/opts/git/srv/app.git main`. Then load the default branch again:

```console runnable
$ git ls-remote git://127.0.0.1/app.git main
adb2754d3fbee3c5ccff16df2baa811c632fb9ef	refs/heads/main
$ docker compose -f git://127.0.0.1/app.git config | grep -A6 command
    command:
      - echo
      - second
    image: busybox:1.37
    networks:
      default: null
    volumes:
$ ls ~/.cache/docker-compose/
1252a8ece9ca9aaf85bbebaec6c245bb1439eca8
3bfd14350a4c74b894d95b8992930e88c4075aaf
adb2754d3fbee3c5ccff16df2baa811c632fb9ef
```

Every run asks the server where the branch is. The new commit got a new folder, and the old ones stay: nothing ever removes them. Delete `~/.cache/docker-compose` yourself when it grows.

The new file has a bind mount, `./site:/srv`, and the source is inside the cache:

```console runnable
$ docker compose -f git://127.0.0.1/app.git#adb2754d3fbee3c5ccff16df2baa811c632fb9ef config
name: use
services:
  web:
    command:
      - echo
      - second
    image: busybox:1.37
    networks:
      default: null
    volumes:
      - type: bind
        source: /home/learner/.cache/docker-compose/adb2754d3fbee3c5ccff16df2baa811c632fb9ef/site
        target: /srv
        bind: {}
networks:
  default:
    name: use_default
```

A bind mount from a git file mounts a folder of the clone, and a different folder after every commit.

Stop the server (`kill $(cat ~/lab/m08/opts/git/daemon.pid)`):

```console runnable
$ docker compose -f git://127.0.0.1/app.git config --services; echo "exit $?"
failed to access repository at git://127.0.0.1/app.git:
 fatal: unable to connect to 127.0.0.1:
127.0.0.1[0: 127.0.0.1]: errno=Connection refused


exit 1
$ docker compose -f git://127.0.0.1/app.git#3bfd14350a4c74b894d95b8992930e88c4075aaf config --services; echo "exit $?"
web
exit 0
```

A branch or a tag needs the server every time, even when its commit is cached. A full commit ID works offline once its folder exists. For a deployment that must not change under you, pin the commit.

One more test while the server is down: can `.env` switch git addresses off? With a git (or OCI) address in `-f`, Compose skips the early reading of `.env` that copies `COMPOSE_*` keys into its environment (shown under *Environment files* below), so it cannot:

```console runnable
$ cat .env 2>/dev/null; echo COMPOSE_EXPERIMENTAL_GIT_REMOTE=false > .env; docker compose -f git://127.0.0.1/app.git config --services; echo "exit $?"; rm .env
failed to access repository at git://127.0.0.1/app.git:
 fatal: unable to connect to 127.0.0.1:
127.0.0.1[0: 127.0.0.1]: errno=Connection refused


exit 1
```

Compose still tried to reach the server: the `false` in `.env` was not seen. Set the variable in the shell.

## Environment files

`~/lab/m08/opts/envs/compose.yaml` interpolates three variables:

```yaml
services:
  web:
    image: busybox:${TAG:-unset}
    environment:
      A: ${A:-unset}
      B: ${B:-unset}
```

```console runnable
$ cat .env one.env two.env
TAG=1.37
A=dotenv
A=one
B=one
B=two
$ docker compose config | grep -E "image:|A:|B:"
      A: dotenv
      B: unset
    image: busybox:1.37
```

### `--env-file`, once or several times

```console runnable
$ docker compose --env-file one.env config | grep -E 'image:|A:|B:'
      A: one
      B: one
    image: busybox:unset
$ docker compose --env-file one.env --env-file two.env config | grep -E 'image:|A:|B:'
      A: one
      B: two
    image: busybox:unset
$ docker compose --env-file two.env --env-file one.env config | grep -E 'image:|A:|B:'
      A: one
      B: one
    image: busybox:unset
$ docker compose --env-file .env --env-file two.env config | grep -E 'image:|A:|B:'
      A: dotenv
      B: two
    image: busybox:1.37
```

- Any `--env-file` replaces `.env`: `TAG` is `unset` from the first command on.
- With several files, a later file wins: `one.env` then `two.env` gives `B: two`, the other order gives `B: one`.
- To keep `.env` and add another file, name `.env` too.

```quiz
id: env-file-replaces
question: "A project has `.env` (with `TAG=1` and `PORT=8080`) and `prod.env` (with `TAG=2` only). Which values does `docker compose --env-file prod.env config` use?"
options:
  - text: "`TAG=2`, and `PORT` is unset: `--env-file` replaces `.env`"
    correct: true
  - "`TAG=2` and `PORT=8080`: `prod.env` is laid over `.env`"
  - "`TAG=1` and `PORT=8080`: `.env` always wins over `--env-file`"
  - "It fails, because both files set `TAG`"
explain: "Any `--env-file` (or `COMPOSE_ENV_FILES`) turns off the automatic `.env`. List it too, `--env-file .env --env-file prod.env`, to get both; the later file wins."
```

### `COMPOSE_ENV_FILES`

The variable is a comma-separated list used when there is no `--env-file` flag:

```console runnable
$ COMPOSE_ENV_FILES=one.env,two.env docker compose config | grep -E 'image:|A:|B:'
      A: one
      B: two
    image: busybox:unset
$ COMPOSE_ENV_FILES=one.env docker compose --env-file two.env config | grep -E 'image:|A:|B:'
      A: unset
      B: two
    image: busybox:unset
```

The flag does not add to the variable, it replaces it: `A` is `unset` because `one.env` was not read. In the source, the variable is only the flag's default value (from the source):

```go
	f.StringArrayVar(&o.EnvFiles, "env-file", defaultStringArrayVar(ComposeEnvFiles), "Specify an alternate environment file")
```

### `COMPOSE_DISABLE_ENV_FILE`

```console runnable
$ COMPOSE_DISABLE_ENV_FILE=1 docker compose config | grep -E 'image:|A:|B:'
      A: unset
      B: unset
    image: busybox:unset
$ COMPOSE_DISABLE_ENV_FILE=true docker compose --env-file one.env config | grep -E 'image:|A:|B:'
      A: one
      B: one
    image: busybox:unset
```

It stops the automatic `.env` only. Files named with `--env-file` (or `COMPOSE_ENV_FILES`) are still read.

Written inside `.env` itself, it switches that file off, values and all:

```console runnable
$ cp .env saved.env; printf "COMPOSE_DISABLE_ENV_FILE=1\nTAG=1.37\nA=dotenv\n" > .env; docker compose config | grep -E "image:|A:|B:"; mv saved.env .env
      A: unset
      B: unset
    image: busybox:unset
```

Compose copies the `COMPOSE_*` keys of `.env` into its environment before loading the project (next section), and the loader then finds `COMPOSE_DISABLE_ENV_FILE=1` there and skips `.env`.

### The shell wins, and missing files fail

```console runnable
$ A=shell docker compose --env-file one.env config | grep -E 'A:'
      A: shell
$ docker compose --env-file nope.env config; echo "exit $?"
couldn't find env file: /home/learner/lab/m08/opts/envs/nope.env
exit 1
$ docker compose config --environment | grep -E '^(TAG|A|B|COMPOSE_[A-Z_]*)='
A=dotenv
COMPOSE_PROJECT_NAME=envs
TAG=1.37
```

- A variable set in the shell beats every env file (`cli.WithOsEnv` comes first, as shown above).
- A missing `--env-file` is an error; a missing `.env` is not.
- `config --environment` shows the merged result.

The docs' page on these variables lists three ways to set them: `.env`, the shell, and (from the docs) "CLI: Passed with `--env` or `-e` flag at runtime." There is no such global flag:

```console runnable
$ docker compose --env COMPOSE_PROJECT_NAME=other config; echo "exit $?"
unknown flag: --env
exit 1
$ docker compose run --rm -e COMPOSE_PROJECT_NAME=other web sh -c "echo \$COMPOSE_PROJECT_NAME; hostname" 2>/dev/null
other
3f45b7b993a8
$ docker ps -a --filter label=com.docker.compose.project=other -q | wc -l
0
```

`-e` exists on `run` and `exec`, where it sets a variable *inside the container*. The container printed `other`, but no project called `other` was created: the one-off belongs to the project in the current folder, `find`. The short global form, `docker compose -e …`, fails with `unknown shorthand flag: 'e' in -e`.

### `COMPOSE_*` keys in `.env`

A `.env` file can hold Compose's own variables. `~/lab/m08/opts/dot/.env` sets five of them, for a project with a service `web` and a service `debug` in the profile `debug`:

```console runnable
$ cat .env
COMPOSE_PROJECT_NAME=fromdotenv
COMPOSE_PROFILES=debug
COMPOSE_PROGRESS=json
COMPOSE_ANSI=never
COMPOSE_ENV_FILES=missing.env
$ docker compose config --services
debug
web
$ docker compose config | head -1
name: fromdotenv
$ docker compose create 2>&1 | head -3
 Container fromdotenv-debug-1 Creating 
 Container fromdotenv-web-1 Creating 
 Container fromdotenv-web-1 Created 
$ COMPOSE_PROFILES= docker compose config --services
web
$ COMPOSE_PROJECT_NAME=fromshell docker compose config | head -1
name: fromshell
```

- `COMPOSE_PROJECT_NAME` and `COMPOSE_PROFILES` worked, and the shell still beats them (even an empty `COMPOSE_PROFILES=` in the shell).
- `COMPOSE_PROGRESS=json` did nothing: the output is plain text, not JSON.
- `COMPOSE_ENV_FILES=missing.env` did nothing either: there was no "couldn't find env file" error.

The reason is when each variable is read. Before running a command, Compose copies the `COMPOSE_*` keys of `.env` into its own process environment (from the source):

```go
	for k, v := range envFromFile {
		if _, ok := os.LookupEnv(k); !ok && strings.HasPrefix(k, "COMPOSE_") {
			if err := os.Setenv(k, v); err != nil {
				return err
			}
		}
	}
```

Anything read after this copy sees the `.env` value. Anything read earlier does not:

- `COMPOSE_PROGRESS` and `COMPOSE_ENV_FILES` are the default values of the `--progress` and `--env-file` flags, computed when the command line is set up, before `.env` is opened.
- `COMPOSE_STATUS_STDOUT` is read when the program starts (in Go's `init()`).
- `COMPOSE_REMOVE_ORPHANS` is read at flag set-up by `down` and after the copy by `up` (see *Orphan containers* below).
- `COMPOSE_ANSI`, `COMPOSE_PARALLEL_LIMIT`, `COMPOSE_FILE`, `COMPOSE_PATH_SEPARATOR`, `COMPOSE_PROJECT_NAME`, `COMPOSE_PROFILES`, `COMPOSE_IGNORE_ORPHANS`, `COMPOSE_COMPATIBILITY` and `COMPOSE_MENU` are read later, so `.env` works for them.

The table at the end of the lesson lists every variable with this answer.

```quiz
id: dotenv-compose-keys
question: "`.env` holds `COMPOSE_PROGRESS=quiet` and `COMPOSE_REMOVE_ORPHANS=true`, and the shell sets neither. What does `docker compose down` do with them?"
options:
  - text: "It uses neither: both are read before `.env` is loaded, as defaults of `--progress` and of `down`'s `--remove-orphans`"
    correct: true
  - "It uses both: every `COMPOSE_*` key in `.env` is copied into Compose's environment"
  - "It uses `COMPOSE_PROGRESS` only"
  - "It uses `COMPOSE_REMOVE_ORPHANS` only, because `down` reads it after `.env`, like `up`"
explain: "`.env` keys are copied into Compose's environment just before the command runs. Flag defaults are computed earlier. `up` reads `COMPOSE_REMOVE_ORPHANS` later and does see it in `.env`; `down` does not."
```


## Progress output

Compose reports what it does (creating a network, starting a container) as progress events. `--progress` picks how they are shown. The project in `~/lab/m08/opts/prog` has one service, `web`, running `sleep infinity` with `init: true`.

### `plain`, the default when stderr is not a terminal

```console runnable
$ docker compose up -d
 Network prog_default Creating 
 Network prog_default Creating 
 Network prog_default Created 
 Network prog_default Created 
 Container prog-web-1 Creating 
 Container prog-web-1 Created 
 Container prog-web-1 Starting 
 Container prog-web-1 Started 
$ docker compose down
 Container prog-web-1 Stopping 
 Container prog-web-1 Stopped 
 Container prog-web-1 Removing 
 Container prog-web-1 Removed 
 Network prog_default Removing 
 Network prog_default Removed 
```

One line per event: a space, the resource, the status, and a trailing space. In this version every event about creating a network or a volume is printed twice, in `plain` and in `json` alike; container events once. This is the mode you get in scripts, CI logs and anything piped, because the default, `auto`, checks whether **stderr** is a terminal. It checks stderr, not stdout, because that is where progress goes. A comment in the source says why (from the source):

```go
// In auto mode we probe Err() (not Out()) because the renderer writes to stderr;
// probing stdout would force plain mode whenever stdout is redirected (e.g.
// `docker compose up | tee log`) while stderr is still a terminal.
```

### `json`, `quiet` and bad values

```console runnable
$ docker compose --progress json up -d
{"id":"Network prog_default","status":"Working","text":"Creating"}
{"id":"Network prog_default","status":"Working","text":"Creating"}
{"id":"Network prog_default","status":"Done","text":"Created"}
{"id":"Network prog_default","status":"Done","text":"Created"}
{"id":"Container prog-web-1","status":"Working","text":"Creating"}
{"id":"Container prog-web-1","status":"Done","text":"Created"}
{"id":"Container prog-web-1","status":"Working","text":"Starting"}
{"id":"Container prog-web-1","status":"Done","text":"Started"}
$ docker compose --progress json down 2>&1 | head -2
{"id":"Container prog-web-1","status":"Working","text":"Stopping"}
{"id":"Container prog-web-1","status":"Done","text":"Stopped"}
$ docker compose --progress quiet up -d; echo "exit $?"
exit 0
$ docker compose --progress none down; echo "exit $?"
exit 0
$ docker compose --progress bogus up -d; echo "exit $?"
unsupported --progress value "bogus"
exit 1
```

- **`json`**: one JSON object per line on stderr. `id` is the resource, `text` what happens to it, and `status` is the state of the task: `Working` while it runs, `Done` when it finishes (the source also has a `Warning` and an `Error` state). This is the mode for tools that parse Compose's output.
- **`quiet`**: nothing at all. Only the exit status tells you it worked. `none` is an undocumented second name for it.
- The value is checked, and a wrong one fails before anything runs.

`COMPOSE_PROGRESS` sets the mode when the flag is absent:

```console runnable
$ COMPOSE_PROGRESS=json docker compose up -d 2>&1 | head -1
{"id":"Network prog_default","status":"Working","text":"Creating"}
$ COMPOSE_PROGRESS=json docker compose --progress quiet down; echo "exit $?"
exit 0
```

### `tty`, the default on a terminal

`--progress tty` draws the progress as a block that is redrawn in place. Piped through `cat -v`, which shows control characters (`^[` is the escape character, `M-` a byte above 127), you see how:

```console runnable
$ docker compose --progress tty up -d 2>&1 | cat -v
^[[?25l^[[0G[+] up 2/2
 ^[[32mM-bM-^\M-^T^[[0m Network prog_default ^[[32mCreated^[[0m                                             ^[[34m0.0s^[[0m
 ^[[32mM-bM-^\M-^T^[[0m Container prog-web-1 ^[[32mStarted^[[0m                                             ^[[34m0.1s^[[0m
^[[?25h$ docker compose --progress tty down 2>&1 | cat -v
^[[?25l^[[0G[+] down 0/1
 ^[[33mM-bM- M-^K^[[0m Container prog-web-1 Stopping                                            ^[[34m0.1s^[[0m
^[[?25h^[[?25l^[[2A^[[0G[+] down 1/2
 ^[[32mM-bM-^\M-^T^[[0m Container prog-web-1 ^[[32mRemoved^[[0m                                             ^[[34m0.1s^[[0m
 ^[[33mM-bM- M-^K^[[0m Network prog_default Removing                                            ^[[34m0.1s^[[0m
^[[?25h^[[?25l^[[3A^[[0G[+] down 2/2
 ^[[32mM-bM-^\M-^T^[[0m Container prog-web-1 ^[[32mRemoved^[[0m                                             ^[[34m0.1s^[[0m
 ^[[32mM-bM-^\M-^T^[[0m Network prog_default ^[[32mRemoved^[[0m                                             ^[[34m0.1s^[[0m
^[[?25h
```

| Sequence | Meaning |
| --- | --- |
| `^[[?25l`, `^[[?25h` | hide the cursor while drawing, show it again |
| `^[[0G` | go to column 0 |
| `^[[2A`, `^[[3A` | go up 2 or 3 lines, to draw over the previous frame |
| `^[[32m`, `^[[33m`, `^[[34m`, `^[[0m` | green, yellow, blue, back to normal |
| `M-bM-^\M-^T` | the three UTF-8 bytes of `✔` |
| `M-bM- M-^K` | the bytes of `⠋`, one frame of the spinner |

- `[+] up 2/2` is the header: the operation and how many of its tasks are done. `down 1/2` became `down 2/2` in the next frame.
- One line per resource, not per event: the line changes from `Stopping` (yellow spinner) to `Removed` (green tick). The column on the right is the time each task took.
- The block is redrawn every 100 ms (a `time.NewTicker(100 * time.Millisecond)` in the source) and once more when the operation ends. `up` was over before the first redraw, so only its final frame appears; `down` lasted two redraws, plus the final one.
- On a real terminal the escape sequences are invisible, and you see the block update in place.

Under a pseudo-terminal (`script` runs a command with its output on one), `auto` picks this display by itself:

```console runnable
$ script -q -c 'docker compose up -d' /dev/null | cat -v
^[[?25l^[[0G[+] up 2/2^M
 ^[[32mM-bM-^\M-^T^[[0m Network prog_default ^[[32mCreated^[[0m                                             ^[[34m0.0s^[[0m^M
 ^[[32mM-bM-^\M-^T^[[0m Container prog-web-1 ^[[32mStarted^[[0m                                             ^[[34m0.1s^[[0m^M
^[[?25h
```

`^M` is the carriage return the terminal adds to each line end.

```quiz
id: progress-default
question: "A CI job runs `docker compose up -d 2> progress.log`. Which progress display does Compose use, with no flag and no variable?"
options:
  - text: "`plain`: `auto` picks `tty` only when stderr is a terminal"
    correct: true
  - "`tty`, the default on every system"
  - "`json`, because the output is a file"
  - "`quiet`, because nobody reads it"
explain: "The default `--progress auto` checks stderr, where the progress goes. `plain` prints one line per event, without colours or cursor moves."
```

## ANSI colour: `--ansi`, `COMPOSE_ANSI` and `NO_COLOR`

`--ansi` takes `auto` (the default), `never` or `always`, and it must agree with `--progress`:

```console runnable
$ docker compose --ansi always --progress plain up -d; echo "exit $?"
can't use --progress plain while ANSI support is forced
exit 1
$ docker compose --ansi never --progress tty up -d; echo "exit $?"
can't use --progress tty while ANSI support is disabled
exit 1
$ COMPOSE_ANSI=never docker compose --progress tty up -d; echo "exit $?"
can't use --progress tty while ANSI support is disabled
exit 1
$ script -q -c 'docker compose --ansi never down' /dev/null | cat -v
 Container prog-web-1 Stopping ^M
 Container prog-web-1 Stopped ^M
 Container prog-web-1 Removing ^M
 Container prog-web-1 Removed ^M
 Network prog_default Removing ^M
 Network prog_default Removed ^M
```

On a terminal, `--ansi never` switches the display to `plain`. Its other job is colour in `logs` and in attached `up`: the coloured `web-1  |` prefix. With `~/lab/m08/opts/menu` running (one service, `web`, that prints `ready`):

```console runnable
$ docker compose logs | cat -v
web-1  | ready
$ docker compose --ansi always logs | cat -v
^[[36mweb-1  | ^[[0mready
$ COMPOSE_ANSI=always docker compose logs | cat -v
^[[36mweb-1  | ^[[0mready
$ COMPOSE_ANSI=0 docker compose logs | cat -v
web-1  | ready
$ COMPOSE_ANSI=1 docker compose logs | cat -v
web-1  | ready
$ docker compose --ansi bogus logs | cat -v
web-1  | ready
$ NO_COLOR=1 docker compose --ansi always logs | cat -v
web-1  | ready
$ NO_COLOR=1 docker compose --ansi always --progress plain down; echo "exit $?"
can't use --progress plain while ANSI support is forced
exit 1
```

- Piped, `auto` gives no colour. `always` (flag or variable) forces the cyan `^[[36m` prefix.
- The docs list the values of `COMPOSE_ANSI` as (from the docs) "`always` or `0`, use TTY mode". `0` is not `always`: it gave no colour, like `1` and like a value that means nothing. Unknown values are not rejected, even on the flag (`--ansi bogus`); they act like `auto`.
- A non-empty `NO_COLOR` removes colour even with `--ansi always`, but it does not change the `--ansi` setting itself, so the `plain` check still fails.

`COMPOSE_ANSI` is read after `.env` is loaded, so `.env` can set it:

```console runnable
$ echo COMPOSE_ANSI=always > .env; docker compose logs | cat -v; rm .env
^[[36mweb-1  | ^[[0mready
```

`--no-ansi` is the old flag. It still works, hidden, with a warning, and cannot be combined with `--ansi`:

```console runnable
$ docker compose --no-ansi ps; echo "exit $?"
option '--no-ansi' is DEPRECATED ! Please use '--ansi' instead.
NAME      IMAGE     COMMAND   SERVICE   CREATED   STATUS    PORTS
exit 0
$ docker compose --no-ansi --ansi never ps; echo "exit $?"
cannot specify DEPRECATED "--no-ansi" and "--ansi". Please use only "--ansi"
exit 1
```

With colour off, the `tty` display loses its colours but keeps its layout:

```console runnable
$ script -q -c 'NO_COLOR=1 docker compose up -d' /dev/null | cat -v
^[[?25l^[[0G[+] up 2/2^M
 M-bM-^\M-^T Network prog_default Created                                             0.0s^M
 M-bM-^\M-^T Container prog-web-1 Started                                             0.1s^M
^[[?25h
```

## Status messages on stdout: `COMPOSE_STATUS_STDOUT`

The docs describe it as (from the docs) "When enabled, Compose writes its internal status and progress messages to `stdout` instead of `stderr`." Try it with `down` on a terminal, stdout sent to a file:

```console runnable
$ script -q -c 'docker compose down >out.txt' /dev/null >/dev/null; cat -v out.txt; echo '(end of out.txt)'
(end of out.txt)
$ script -q -c 'COMPOSE_STATUS_STDOUT=1 docker compose up -d >out.txt' /dev/null >/dev/null; cat -v out.txt
$ script -q -c 'COMPOSE_STATUS_STDOUT=1 docker compose down 2>/dev/null' /dev/null | cat -v
```

Nothing moved. The progress stayed on stderr (the last command sent stderr to `/dev/null`, and nothing was left). In the source, the variable picks the writer for one kind of event only (from the source):

```go
func stdinfo(dockerCli command.Cli) io.Writer {
	if stdioToStdout {
		return dockerCli.Out()
	}
	return dockerCli.Err()
}
```

and the `tty` display (the only one given that writer) uses it here:

```go
	for _, e := range events {
		if e.ID == "Compose" {
			_, _ = fmt.Fprintln(w.info, ErrorColor(e.Details))
			continue
		}
```

Events with the ID `Compose` are about the whole project, and v5.5.1 has two: `Gracefully Stopping... press Ctrl+C again to force` and `Aborting on container exit...`, both from an attached `up`. `~/lab/m08/opts/abort` has a `job` that prints a line and exits after one second, and a `web` that runs forever. With `--abort-on-container-exit`, `up` stops everything when `job` exits:

```console runnable
$ docker compose up --abort-on-container-exit >out.txt 2>err.txt; echo "exit $?"; echo "--- stdout"; cat out.txt; echo "--- stderr"; cat err.txt
exit 0
--- stdout
Attaching to job-1, web-1
job-1  | job finished
job-1 exited with code 0
web-1 exited with code 143
--- stderr
 Network abort_default Creating 
 Network abort_default Creating 
 Network abort_default Created 
 Network abort_default Created 
 Container abort-web-1 Creating 
 Container abort-job-1 Creating 
 Container abort-web-1 Created 
 Container abort-job-1 Created 
 Container abort-job-1 Starting 
 Container abort-web-1 Starting 
 Container abort-job-1 Started 
 Container abort-web-1 Started 
 Compose Stopping Aborting on container exit...
 Container abort-job-1 Stopping 
 Container abort-web-1 Stopping 
 Container abort-job-1 Stopped 
 Container abort-web-1 Stopped 
```

- The logs (`Attaching to`, `job-1  | …`, `exited with code`) are on stdout. `web-1 exited with code 143` is 128 + 15, SIGTERM.
- In `plain` mode the `Compose` event is an ordinary line on stderr, and the variable changes nothing.

On a terminal, with stdout in `out.txt` and the terminal's output in `tty.txt`:

```console runnable
$ script -q -c 'docker compose up --abort-on-container-exit >out.txt' /dev/null > tty.txt; echo '--- stdout'; cat out.txt; echo '--- terminal'; cat -v tty.txt
--- stdout
Attaching to job-1, web-1
job-1  | job finished
^M^[[Kjob-1 exited with code 0
^M^[[Kweb-1 exited with code 143
--- terminal
^[[31m^[[1mAborting on container exit...^[[0m^M
Container abort-web-1 ^[[32mStopping^[[0m ^M
Container abort-job-1 ^[[32mStopping^[[0m ^M
Container abort-job-1 ^[[32mStopped^[[0m ^M
Container abort-web-1 ^[[32mStopped^[[0m ^M
$ script -q -c 'COMPOSE_STATUS_STDOUT=1 docker compose up --abort-on-container-exit >out.txt' /dev/null > tty.txt; echo '--- stdout'; cat out.txt; echo '--- terminal'; cat -v tty.txt
--- stdout
Attaching to job-1, web-1
job-1  | job finished
^M^[[Kjob-1 exited with code 0
^[[31m^[[1mAborting on container exit...^[[0m
^M^[[Kweb-1 exited with code 143
--- terminal
Container abort-web-1 ^[[32mStopping^[[0m ^M
Container abort-job-1 ^[[32mStopping^[[0m ^M
Container abort-job-1 ^[[32mStopped^[[0m ^M
Container abort-web-1 ^[[32mStopped^[[0m ^M
```

With the variable, the red `Aborting on container exit...` line moved from the terminal to stdout, between the logs. Nothing else moved. So `COMPOSE_STATUS_STDOUT` matters only for those two messages, on a terminal, and it is read when the program starts, so `.env` cannot set it.

(`^M^[[K` before `exited with code` is a carriage return and "erase to end of line", written to stdout by the log printer, piped or not.)

```quiz
id: status-stdout
question: "A CI job, with no terminal, runs `COMPOSE_STATUS_STDOUT=1 docker compose up -d > out.txt`. What does `out.txt` contain?"
options:
  - text: "Nothing: the progress stays on stderr, and the variable only moves two project-wide messages of the `tty` display"
    correct: true
  - "Every progress line, moved from stderr to stdout"
  - "Only the `Created` and `Started` lines"
  - "Only errors"
explain: "`COMPOSE_STATUS_STDOUT` sends the `Compose` events (`Aborting on container exit...` and `Gracefully Stopping...`) to stdout, and only in the `tty` display. In `plain` mode they are ordinary lines on stderr."
```

## Parallelism: `--parallel` and `COMPOSE_PARALLEL_LIMIT`

`--parallel` caps how many operations Compose runs at once. `-1`, the default, means no cap. The project in `~/lab/m08/opts/par` has three services, `a`, `b` and `c`, each running `sleep infinity` without an init, so `SIGTERM` is ignored and each stop takes the whole `stop_grace_period: 2s`:

```console runnable
$ time docker compose stop
 Container par-b-1 Stopping 
 Container par-a-1 Stopping 
 Container par-c-1 Stopping 
 Container par-a-1 Stopped 
 Container par-c-1 Stopped 
 Container par-b-1 Stopped 

real	0m2.233s
user	0m0.029s
sys	0m0.010s
$ time docker compose --parallel 1 stop
 Container par-a-1 Stopping 
 Container par-b-1 Stopping 
 Container par-c-1 Stopping 
 Container par-b-1 Stopped 
 Container par-c-1 Stopped 
 Container par-a-1 Stopped 

real	0m2.205s
user	0m0.023s
sys	0m0.007s
$ docker compose --parallel 1 start
 Container par-b-1 Starting 
 Container par-c-1 Starting 
 Container par-a-1 Starting 
 Container par-b-1 Started 
 Container par-c-1 Started 
 Container par-a-1 Started 
```

One at a time would take 6 seconds. It took 2.2 either way: all three stopped together, and started together. `--parallel` does not apply to `stop` and `start`. In the source, the limit is used in the image operations (from the source, `pkg/compose`):

| File | Operation |
| --- | --- |
| `pull.go` (twice) | `pull`, and the images `up` pulls |
| `push.go` | `push` |
| `image_pruner.go` | removing images with `down --rmi` |
| `build_classic.go` | builds with the classic builder (`DOCKER_BUILDKIT=0`) |

With `pull`, it shows. Three services use images from a local registry on `localhost:5000`, deleted locally between runs:

```console runnable
$ docker compose pull
 Image localhost:5000/one:1 Pulling 
 Image localhost:5000/two:1 Pulling 
 Image localhost:5000/three:1 Pulling 
 Image localhost:5000/three:1 Pulled 
 Image localhost:5000/two:1 Pulled 
 Image localhost:5000/one:1 Pulled 
$ docker rmi localhost:5000/one:1 localhost:5000/two:1 localhost:5000/three:1 >/dev/null; docker compose --parallel 1 pull
 Image localhost:5000/one:1 Pulling 
 Image localhost:5000/one:1 Pulled 
 Image localhost:5000/two:1 Pulling 
 Image localhost:5000/two:1 Pulled 
 Image localhost:5000/three:1 Pulling 
 Image localhost:5000/three:1 Pulled 
$ docker rmi localhost:5000/one:1 localhost:5000/two:1 localhost:5000/three:1 >/dev/null; COMPOSE_PARALLEL_LIMIT=1 docker compose pull | head -2
 Image localhost:5000/three:1 Pulling 
 Image localhost:5000/three:1 Pulled 
 Image localhost:5000/one:1 Pulling 
 Image localhost:5000/one:1 Pulled 
 Image localhost:5000/two:1 Pulling 
 Image localhost:5000/two:1 Pulled 
```

- Without a cap, the three pulls overlap. With `--parallel 1` or `COMPOSE_PARALLEL_LIMIT=1`, each pull ends before the next begins. The order is not fixed.
- `| head -2` did not cut the last output: the progress lines are on stderr, and the pipe only carries stdout.

This is the use case the reference gives for the flag (from the reference): "`docker compose --parallel 1 pull`", to pull one image at a time.

The variable is checked, a flag beats it, and `.env` can set it:

```console runnable
$ COMPOSE_PARALLEL_LIMIT=one docker compose ps; echo "exit $?"
COMPOSE_PARALLEL_LIMIT must be an integer (found: "one")
exit 1
$ COMPOSE_PARALLEL_LIMIT=one docker compose --parallel 2 ps --format "{{.Name}}"
$ echo COMPOSE_PARALLEL_LIMIT=1 > .env; docker compose --verbose start 2>&1 | grep -i concurrency
time="2026-09-30T03:20:29Z" level=debug msg="Limiting max concurrency to 1 jobs"
$ rm .env; docker compose --parallel 0 --verbose start 2>&1 | grep -ci concurrency
0
```

- With `--parallel 2` on the command line, the bad variable is not even parsed. (`ps` printed nothing because the project was stopped.)
- `--verbose` is a hidden global flag that turns on debug logging. It shows the limit Compose applied: `1`, from `.env`.
- `0` means no limit, like `-1`: Compose applies a limit only when the value is above 0.

```quiz
id: parallel-scope
question: "Three containers ignore `SIGTERM`, and each has `stop_grace_period: 2s`. About how long does `docker compose --parallel 1 stop` take?"
options:
  - text: "About 2 seconds: `--parallel` does not limit `stop`, so the three stop together"
    correct: true
  - "About 6 seconds: one container at a time"
  - "About 30 seconds: `--parallel 1` also brings back the 10-second default"
  - "It fails: `--parallel` works only with `pull` and `push`"
explain: "In v5.5.1 the limit applies to pulls, pushes, removing images with `down --rmi` and classic builds. Other commands accept the flag and ignore it."
```

## `--dry-run`

`--dry-run` runs a command without changing anything. With `par` stopped and removed:

```console runnable
$ docker compose --dry-run up -d
 Network par_default Creating 
 Network par_default Creating 
 Network par_default Created 
 Network par_default Created 
 Container par-c-1 Creating 
 Container par-b-1 Creating 
 Container par-a-1 Creating 
 Container par-b-1 Created 
 Container par-c-1 Created 
 Container par-a-1 Created 
 Container par-c-1 Starting 
 Container par-c-1 Started 
 Container par-a-1 Starting 
 Container par-b-1 Starting 
 Container par-b-1 Started 
 Container par-a-1 Started 
$ docker ps -aq --filter label=com.docker.compose.project=par | wc -l
0
```

The output is the same as a real `up`, and nothing was created. The reference's example marks every line with `DRY-RUN MODE -`; v5.5.1 prints no marker, in `plain` mode or on a terminal:

```console runnable
$ script -q -c 'docker compose --dry-run up -d' /dev/null | cat -v
^[[?25l^[[0G[+] up 4/4^M
 ^[[32mM-bM-^\M-^T^[[0m Network par_default ^[[32mCreated^[[0m                                              ^[[34m0.0s^[[0m^M
 ^[[32mM-bM-^\M-^T^[[0m Container par-c-1   ^[[32mStarted^[[0m                                              ^[[34m0.0s^[[0m^M
 ^[[32mM-bM-^\M-^T^[[0m Container par-a-1   ^[[32mStarted^[[0m                                              ^[[34m0.0s^[[0m^M
 ^[[32mM-bM-^\M-^T^[[0m Container par-b-1   ^[[32mStarted^[[0m                                              ^[[34m0.0s^[[0m^M
^[[?25h
```

Nothing on screen says it was a dry run. Now with the project really running:

```console runnable
$ docker compose --dry-run stop
 Container par-a-1 Stopping 
 Container par-a-1 Stopped 
 Container par-b-1 Stopping 
 Container par-b-1 Stopped 
 Container par-c-1 Stopping 
 Container par-c-1 Stopped 
$ docker compose --dry-run down
 Container par-c-1 Stopping 
 Container par-a-1 Stopping 
 Container par-a-1 Stopped 
 Container par-a-1 Removing 
 Container par-a-1 Removed 
 Container par-c-1 Stopped 
 Container par-c-1 Removing 
 Container par-c-1 Removed 
 Container par-b-1 Stopping 
 Container par-b-1 Stopped 
 Container par-b-1 Removing 
 Container par-b-1 Removed 
 Network par_default Removing 
 Network par_default Resource is still in use 
$ docker compose --dry-run rm -f; echo "exit $?"
No stopped containers
exit 0
$ docker compose --dry-run kill
 Container par-c-1 Killing 
 Container par-c-1 Killed 
 Container par-b-1 Killing 
 Container par-b-1 Killed 
 Container par-a-1 Killing 
 Container par-a-1 Killed 
$ docker compose --dry-run restart
 Container par-a-1 Restarting 
 Container par-a-1 Started 
 Container par-b-1 Restarting 
 Container par-b-1 Started 
 Container par-c-1 Restarting 
 Container par-c-1 Started 
$ docker compose --dry-run up -d --force-recreate a
 Container par-a-1 Recreate 
 Container par-a-1 Recreated 
 Container b3995bf49267_par-a-1 Starting 
 Container b3995bf49267_par-a-1 Started 
$ docker compose --dry-run --progress json stop a
{"id":"Container par-a-1","status":"Working","text":"Stopping"}
{"id":"Container par-a-1","status":"Done","text":"Stopped"}
$ docker compose ps --format "{{.Name}} {{.State}}"
par-a-1 running
par-b-1 running
par-c-1 running
```

- The dry run reads the real state: `rm -f` found no stopped containers, and the steps follow what exists.
- It can be wrong at the end: `down` pretended to remove the containers, then asked the real daemon to remove the network, which still had three containers on it: `Resource is still in use`. A real `down` removes it.
- `b3995bf49267_par-a-1` shows how a recreate works: the old container is renamed with a prefix of its ID, and the new one takes the name. In a dry run the rename is only pretended, so the made-up name appears.
- After all of it, the three containers are still running.

Commands that only read, and commands that need a process in a container:

```console runnable
$ docker compose --dry-run ps; echo "exit $?"
NAME      IMAGE          COMMAND            SERVICE   CREATED                  STATUS                  PORTS
par-a-1   busybox:1.37   "sleep infinity"   a         Less than a second ago   Up Less than a second   
par-b-1   busybox:1.37   "sleep infinity"   b         Less than a second ago   Up Less than a second   
par-c-1   busybox:1.37   "sleep infinity"   c         Less than a second ago   Up Less than a second   
exit 0
$ docker compose --dry-run ls; echo "exit $?"
NAME                STATUS              CONFIG FILES
par                 running(3)          /home/learner/lab/m08/opts/par/compose.yaml
exit 0
$ docker compose --dry-run logs; echo "exit $?"
exit 0
$ docker compose --dry-run pull
 Image busybox:1.37 Pulling 
 Image busybox:1.37 Pulled 
$ docker compose --dry-run exec a hostname; echo "exit $?"
interactive exec is not supported in dry-run mode
exit 1
$ docker compose --dry-run exec -T a hostname; echo "exit $?"
interactive exec is not supported in dry-run mode
exit 1
$ docker compose --dry-run run --rm a echo hi; echo "exit $?"
 Container par-a-run-6a22e6a5a385 Creating 
 Container par-a-run-6a22e6a5a385 Created 
interactive run is not supported in dry-run mode
exit 1
```

- The reference says (from the reference) that dry run "can't be used with `ps`, `ls`, `logs`". In v5.5.1 they run normally, because they change nothing.
- `pull` reported `Pulled` and pulled nothing.
- `exec` and `run` refuse, even `exec -T`, which is not interactive. `run` gets as far as a pretended `Created`; no container exists afterwards.

```quiz
id: dry-run-output
question: "Which statement about `docker compose --dry-run down` in v5.5.1 is true?"
options:
  - text: "Its lines look like a real run's, with no marker, and a later step can report an error a real run would not have"
    correct: true
  - "Every line starts with `DRY-RUN MODE -`"
  - "It prints nothing unless `--verbose` is set"
  - "It stops the containers but does not remove them"
explain: "The dry run reads the real state and pretends every change. A step that depends on a pretended change, such as removing a network whose containers were only pretend-removed, asks the real daemon and fails."
```


## Orphan containers

An *orphan* is a container that has the project's label but belongs to a service that is no longer in the file, usually after a service was renamed or deleted. `~/lab/m08/opts/orph` started with two services, `web` and `old`; then `old` was deleted from `compose.yaml`:

```console runnable
$ docker compose up -d
time="2026-09-30T03:19:04Z" level=warning msg="Found orphan containers (orph-old-1) for this project. If you removed or renamed this service in your compose file, you can run this command with the --remove-orphans flag to clean it up."
 Container orph-web-1 Running 
$ docker compose ps --format "{{.Name}} {{.Service}}"
orph-old-1 old
orph-web-1 web
$ docker compose ps -a --format "{{.Name}}" --orphans=false
orph-web-1
```

- `up` warns, and leaves `orph-old-1` running.
- `ps` lists orphans with the rest; `ps --orphans=false` hides them.

### `COMPOSE_IGNORE_ORPHANS`

```console runnable
$ COMPOSE_IGNORE_ORPHANS=1 docker compose up -d
 Container orph-web-1 Running 
$ echo COMPOSE_IGNORE_ORPHANS=true > .env; docker compose up -d
 Container orph-web-1 Running 
$ docker compose up -d --remove-orphans; echo "exit $?"
cannot combine COMPOSE_IGNORE_ORPHANS and --remove-orphans
exit 1
```

The warning is gone, from the shell or from `.env`: `up` reads it from the project's environment, which includes `.env`. It cannot be combined with removing them.

### `COMPOSE_REMOVE_ORPHANS`

The docs: (from the docs) "When enabled, Compose automatically removes orphaned containers when updating a service or stack." It stands for `--remove-orphans`, and counts as the flag in the error:

```console runnable
$ rm .env; COMPOSE_IGNORE_ORPHANS=1 COMPOSE_REMOVE_ORPHANS=1 docker compose up -d; echo "exit $?"
cannot combine COMPOSE_IGNORE_ORPHANS and --remove-orphans
exit 1
```

Other commands see orphans too:

```console runnable
$ docker compose run --rm web true
time="2026-09-30T03:19:05Z" level=warning msg="Found orphan containers (orph-old-1) for this project. If you removed or renamed this service in your compose file, you can run this command with the --remove-orphans flag to clean it up."
 Container orph-web-run-6177e9aac2ad Creating 
 Container orph-web-run-6177e9aac2ad Created 
$ docker compose kill; docker compose ps -a --format "{{.Name}} {{.State}}"
 Container orph-web-1 Killing 
 Container orph-web-1 Killed 
orph-old-1 running
orph-web-1 exited
$ docker compose kill --remove-orphans; docker compose ps -a --format "{{.Name}} {{.State}}"
 Container orph-old-1 Killing 
 Container orph-old-1 Killed 
orph-old-1 exited
orph-web-1 exited
$ docker compose down
 Container orph-web-1 Stopping 
 Container orph-web-1 Stopped 
 Container orph-web-1 Removing 
 Container orph-web-1 Removed 
 Network orph_default Removing 
 Network orph_default Removed 
$ docker ps -a --filter label=com.docker.compose.project=orph --format "{{.Names}} {{.State}}"
orph-old-1 exited
```

- `run` warns like `up`.
- `kill` skips orphans; `kill --remove-orphans` kills them (it does not remove them, despite the flag's name).
- `down` without the flag leaves the orphan behind, silently. Here the network could still be removed, because `orph-old-1` was no longer running.

Now `down` with the variable, first from `.env`, then from the shell:

```console runnable
$ echo COMPOSE_REMOVE_ORPHANS=1 > .env; docker compose down
$ COMPOSE_REMOVE_ORPHANS=1 docker compose down
 Container orph-old-1 Stopping 
 Container orph-old-1 Stopped 
 Container orph-old-1 Removing 
 Container orph-old-1 Removed 
$ docker ps -a --filter label=com.docker.compose.project=orph --format "{{.Names}}" | wc -l
0
```

From `.env`, `down` ignored it; from the shell, it removed the orphan. The two commands read the variable at different times (from the source):

```go
// up.go, in PreRunE, after .env has been loaded
			if !cmd.Flags().Changed("remove-orphans") {
				create.removeOrphans = utils.StringToBool(os.Getenv(ComposeRemoveOrphans))
			}
```

```go
// down.go, when the flags are defined, before .env is loaded
	removeOrphans := utils.StringToBool(os.Getenv(ComposeRemoveOrphans))
	flags.BoolVar(&opts.removeOrphans, "remove-orphans", removeOrphans, "Remove containers for services not defined in the Compose file")
```

Put `COMPOSE_REMOVE_ORPHANS` in the shell, not in `.env`, if `down` should use it.

## `--all-resources`

By default Compose only creates the networks and volumes that some *selected* service uses. `~/lab/m08/opts/allres` has `web`; `tools`, in the profile `tools`, which uses the network `backoffice` and the volume `archive`; and a network `spare` and a volume `scratch` that nothing uses:

```yaml
services:
  web:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    init: true
  tools:
    image: busybox:1.37
    profiles: [tools]
    networks: [backoffice]
    volumes: [archive:/archive]
networks:
  spare: {}
  backoffice: {}
volumes:
  archive: {}
  scratch: {}
```

```console runnable
$ docker compose config --networks; docker compose config --volumes
default
$ docker compose --all-resources config --networks; docker compose --all-resources config --volumes
backoffice
default
spare
scratch
archive
$ docker compose up -d
 Network allres_default Creating 
 Network allres_default Creating 
 Network allres_default Created 
 Network allres_default Created 
 Container allres-web-1 Creating 
 Container allres-web-1 Created 
 Container allres-web-1 Starting 
 Container allres-web-1 Started 
```

Without the flag, the model has only `default`, the network `web` uses: `backoffice` and `archive` belong to an inactive profile, and `spare` and `scratch` to nobody. With it, everything declared is kept:

```console runnable
$ docker compose --all-resources up -d
 Network allres_backoffice Creating 
 Network allres_backoffice Creating 
 Network allres_spare Creating 
 Network allres_spare Creating 
 Volume allres_archive Creating 
 Volume allres_archive Creating 
 Network allres_default Creating 
 Network allres_default Creating 
 Volume allres_scratch Creating 
 Volume allres_scratch Creating 
 Volume allres_archive Created 
 Volume allres_archive Created 
 Volume allres_scratch Created 
 Volume allres_scratch Created 
 Network allres_backoffice Created 
 Network allres_backoffice Created 
 Network allres_spare Created 
 Network allres_spare Created 
 Network allres_default Created 
 Network allres_default Created 
 Container allres-web-1 Creating 
 Container allres-web-1 Created 
 Container allres-web-1 Starting 
 Container allres-web-1 Started 
$ docker compose down -v
 Container allres-web-1 Stopping 
 Container allres-web-1 Stopped 
 Container allres-web-1 Removing 
 Container allres-web-1 Removed 
 Network allres_default Removing 
 Network allres_default Removed 
$ docker network ls --filter label=com.docker.compose.project=allres --format "{{.Name}}"; docker volume ls --filter label=com.docker.compose.project=allres --format "{{.Name}}"
allres_backoffice
allres_spare
allres_archive
allres_scratch
$ docker compose --all-resources down -v
 Network allres_spare Removing 
 Network allres_backoffice Removing 
 Volume allres_archive Removing 
 Volume allres_scratch Removing 
 Volume allres_archive Removed 
 Volume allres_scratch Removed 
 Network allres_spare Removed 
 Network allres_backoffice Removed 
```

`down` works on the same reduced model. Resources created with `--all-resources` have to be removed with it: a plain `down -v` left four of them behind.

A file whose services are all in inactive profiles, `only.yaml` (one service `batch` in the profile `nightly`, and a volume `keep`):

```console runnable
$ docker compose -f only.yaml up -d; echo "exit $?"
no service selected
exit 1
$ docker compose -f only.yaml --all-resources up -d; echo "exit $?"
 Volume allres_keep Creating 
 Volume allres_keep Creating 
 Network allres_default Creating 
 Network allres_default Creating 
 Volume allres_keep Created 
 Volume allres_keep Created 
 Network allres_default Created 
 Network allres_default Created 
exit 0
```

`up` refuses to run with no service, unless `--all-resources` is set; then it creates the network and volume and no container. The check in `up.go` (from the source):

```go
			if !p.All && len(project.Services) == 0 {
				return fmt.Errorf("no service selected")
			}
```

`docker compose build` always behaves as if the flag were set, so that resources used only through `additional_contexts` are not dropped.

```quiz
id: all-resources-down
question: "`docker compose --all-resources up -d` created a network and a volume that no service uses. Which command removes them?"
options:
  - text: "`docker compose --all-resources down -v`"
    correct: true
  - "`docker compose down -v`"
  - "`docker compose down --remove-orphans`"
  - "`docker compose rm -v`"
explain: "Without `--all-resources`, Compose drops unused networks and volumes from the model, so `down` does not know about them. Use the same flag on both sides."
```

## `--compatibility`

Compose v1 named containers with underscores. `--compatibility` brings that back:

```console runnable
$ docker compose --compatibility up -d
 Network compat_default Creating 
 Network compat_default Creating 
 Network compat_default Created 
 Network compat_default Created 
 Container compat_web_1 Creating 
 Container compat_web_1 Created 
 Container compat_web_1 Starting 
 Container compat_web_1 Started 
$ docker compose ps --format "{{.Name}}"
compat_web_1
$ docker compose up -d
 Container compat_web_1 Running 
$ docker compose up -d --force-recreate
 Container compat_web_1 Recreate 
 Container compat_web_1 Recreated 
 Container compat-web-1 Starting 
 Container compat-web-1 Started 
```

- Only names change: `compat_web_1`, and the network was `compat_default` either way.
- Compose finds its containers by label, not by name, so a later `up` without the flag keeps `compat_web_1` (`Running`). Only a recreate gives it the new name, `compat-web-1`.

One-off containers follow it too, and so does `COMPOSE_COMPATIBILITY`, which is not in the docs' list of variables but works from the shell and from `.env`:

```console runnable
$ docker compose --compatibility run --rm -T web hostname >/dev/null; docker compose --compatibility run -d web sleep 5; docker ps --format "{{.Names}}" | grep compat
 Container compat_web_run_7ac3ab8c0af6 Creating 
 Container compat_web_run_7ac3ab8c0af6 Created 
 Container compat_web_run_c14c908ba8e3 Creating 
 Container compat_web_run_c14c908ba8e3 Created 
c4fcecbd697e28d7a354162b06026e43a253975739c93d3416612df01b1fe47d
compat_web_run_c14c908ba8e3
compat-web-1
$ COMPOSE_COMPATIBILITY=true docker compose --compatibility up -d --scale web=2 2>&1 | tail -2
 Container compat_web_2 Starting 
 Container compat_web_2 Started 
$ echo COMPOSE_COMPATIBILITY=1 > .env; docker compose up -d --force-recreate 2>&1 | tail -2; docker ps --format "{{.Names}}" | grep compat
 Container compat_web_1 Starting 
 Container compat_web_1 Started 
compat_web_1
compat_web_run_c14c908ba8e3
```

- `run -d` printed the new container's ID; `compat_web_run_c14c908ba8e3` is its name, with `_` too.
- The scaled replica is `compat_web_2`.
- The last `up`, with the variable only in `.env`, recreated `web` (and scaled it back to one) under the old name `compat_web_1`.

In the source, the whole mode is one line: when the flag or the variable is set, Compose's name separator becomes `_` (from the source):

```go
	if o.Compatibility || utils.StringToBool(options.Environment[ComposeCompatibility]) {
		api.Separator = "_"
	}
```

Use it only for scripts that still expect v1 names.

```quiz
id: compatibility-names
question: "With `--compatibility`, `up` created `shop_web_1`. What does a later `docker compose up -d --force-recreate`, without the flag, name the container?"
options:
  - text: "`shop-web-1`: the recreated container takes the name of the current mode"
    correct: true
  - "`shop_web_1`: the name is stored in a label and kept"
  - "`shop_web_2`: a recreate adds a replica"
  - "Nothing: `up` fails because a container with another naming scheme exists"
explain: "Compose finds its containers by label, so a plain `up` keeps `shop_web_1` running. Only a new container, from a recreate, gets the hyphenated name."
```

## The menu: `--menu` and `COMPOSE_MENU`

An attached `up` on a terminal shows a one-line menu at the bottom of the screen. Driven here through a pseudo-terminal of 24 lines by 100 columns, with `TERM=xterm` (without `TERM`, the menu fails to start with `could not start menu, an error occurred while starting: Error while reading terminfo data:terminfo: TERM environment variable not set`), and the key `d` pressed after 4 seconds:

```console runnable
$ python3 ~/ptydrive.py 'TERM=xterm docker compose up' d 4 20 | cat -v
^[[?25l^[[0G[+] up 2/2^M
 ^[[32mM-bM-^\M-^T^[[0m Network menu_default ^[[32mCreated^[[0m                                                                 ^[[34m0.0s^[[0m^M
 ^[[32mM-bM-^\M-^T^[[0m Container menu-web-1 ^[[32mCreated^[[0m                                                                 ^[[34m0.0s^[[0m^M
^[[?25hAttaching to web-1^M
…
^[[0G^[[2A^[[0G^[[s^[7^[[24;0H^[[0K^[[1;38;2;0;0;0;48;2;255;255;255mw^[[0m^[[2m Enable Watch^[[0m   ^[[1;38;2;0;0;0;48;2;255;255;255md^[[0m^[[2m Detach^[[0m^[[0G^[[u^[8…
$ docker compose ps --format "{{.Name}} {{.State}}"
menu-web-1 running
```

- `^[[s^[7` and `^[[u^[8` save and restore the cursor, so the logs keep printing where they were. `^[[24;0H` jumps to line 24, the last one, and `^[[0K` clears it.
- `^[[1;38;2;0;0;0;48;2;255;255;255m` is bold, black on white: the key. `^[[2m` is dim: its label. On screen: **w** Enable Watch   **d** Detach.
- `d` detached: `docker compose up` exited by itself, and the container kept running.

The menu's entries, from the source (`cmd/formatter/shortcut.go`):

| Key | Entry | Shown when |
| --- | --- | --- |
| `v` | View in Docker Desktop | Docker Desktop is running |
| `o` | View Config | Docker Desktop is running |
| `l` | View Logs | Docker Desktop's logs view is enabled |
| `w` | Enable Watch / Disable Watch | always |
| `d` | Detach | always |

This lab has no Docker Desktop, so only `w` and `d` appeared. The docs also mention Docker Debug in the menu; v5.5.1 has no such entry. `w` on a project without `develop.watch` prints an error:

```console runnable
$ python3 ~/ptydrive.py 'TERM=xterm docker compose up' w 4 8 | cat -v | grep -o 'watch is not yet configured[^^]*' | head -1
watch is not yet configured. Learn more: 
```

(followed by the link to the file-watch docs, in colour, which the `grep` pattern stops before.)

Turning it off:

```console runnable
$ python3 ~/ptydrive.py 'TERM=xterm COMPOSE_MENU=0 docker compose up' d 4 8 | cat -v
^[[?25l^[[0G[+] up 1/1^M
 ^[[32mM-bM-^\M-^T^[[0m Container menu-web-1 ^[[32mRunning^[[0m                                                                 ^[[34m0.0s^[[0m^M
^[[?25hAttaching to web-1^M
d
[pty.py: killed after timeout]
$ python3 ~/ptydrive.py 'TERM=xterm docker compose up --menu=false' d 4 8 | cat -v
^[[?25l^[[0G[+] up 1/1^M
 ^[[32mM-bM-^\M-^T^[[0m Container menu-web-1 ^[[32mRunning^[[0m                                                                 ^[[34m0.0s^[[0m^M
^[[?25hAttaching to web-1^M
d
[pty.py: killed after timeout]
$ docker compose up -d --menu; echo "exit $?"
 Container menu-web-1 Running 
exit 0
```

- With the menu off, `d` is an ordinary key: the terminal echoed it, and `up` stayed attached until the driver killed it after 8 seconds.
- `--menu` with `-d` is accepted and ignored.
- The docs say the default is on only for Compose installed with Docker Desktop. In v5.5.1 (the source's `resolveNavigationMenu`), the menu is off when stdout is not a terminal; otherwise `--menu` decides, then `COMPOSE_MENU`, and the default is on. This lab's Compose is a plain Linux install, and the menu was on. `up` then adds two more conditions (`display.Mode != display.ModePlain && dockerCli.In().IsTerminal()` in `runUp`): the menu is also off with `--progress plain` and when stdin is not a terminal, as the lesson on `up` and `down` shows.

`ptydrive.py` is a small Python script that runs a command on a pseudo-terminal of 24 × 100, presses one key after a delay, prints everything the command wrote, and kills it after a time limit (`python3 ~/ptydrive.py '<command>' <key> <delay> <limit>`). It is only a way to show a terminal feature in a lesson; on your own machine, run `docker compose up` in a terminal.

```quiz
id: menu-off
question: "Why does `docker compose up > up.log` never show the `w Enable Watch   d Detach` menu, even in a terminal?"
options:
  - text: "The menu is off whenever stdout is not a terminal, whatever `--menu` or `COMPOSE_MENU` say"
    correct: true
  - "The menu is only shown with Docker Desktop"
  - "The menu needs `--menu`; it is off by default"
  - "The menu is only shown with `up --watch`"
explain: "`resolveNavigationMenu` checks stdout first. When stdout is a terminal, `--menu`, then `COMPOSE_MENU`, then the default (on) decide; `up` also needs stdin to be a terminal and a display other than `plain`."
```

## Variables that do nothing here

### `COMPOSE_CONVERT_WINDOWS_PATHS`

The docs: (from the docs) "When enabled, Compose performs path conversion from Windows-style to Unix-style in volume definitions." `~/lab/m08/opts/win` mounts `C:\Users\lab\site` and `D:\data`:

```console runnable
$ docker compose config
name: win
services:
  web:
    image: busybox:1.37
    networks:
      default: null
    volumes:
      - type: bind
        source: C:\Users\lab\site
        target: /srv
        bind: {}
      - type: bind
        source: D:\data
        target: /data
networks:
  default:
    name: win_default
$ COMPOSE_CONVERT_WINDOWS_PATHS=1 docker compose config
name: win
services:
  web:
    image: busybox:1.37
    networks:
      default: null
    volumes:
      - type: bind
        source: C:\Users\lab\site
        target: /srv
        bind: {}
      - type: bind
        source: D:\data
        target: /data
networks:
  default:
    name: win_default
```

Identical. The conversion in compose-go (from the source):

```go
func convertVolumePath(volume types.ServiceVolumeConfig) types.ServiceVolumeConfig {
	volumeName := strings.ToLower(filepath.VolumeName(volume.Source))
	if len(volumeName) != 2 {
		return volume
	}

	convertedSource := fmt.Sprintf("/%c%s", volumeName[0], volume.Source[len(volumeName):])
	convertedSource = strings.ReplaceAll(convertedSource, "\\", "/")

	volume.Source = convertedSource
	return volume
}
```

Go's `filepath.VolumeName` returns a drive letter such as `C:` only in a Windows build; on Linux and macOS it always returns `""`, so the function returns the volume unchanged. On Windows, `C:\Users\lab\site` would become `/c/Users/lab/site`. The variable is for Compose running on Windows against a Linux engine.

### `COMPOSE_EXPERIMENTAL`

The docs: (from the docs) "This is an opt-out variable. When turned off it deactivates the experimental features."

```console runnable
$ COMPOSE_EXPERIMENTAL=false docker compose alpha viz
viz command is EXPERIMENTAL
digraph "menu" {
	layout=dot;
	"web" [style="filled" label=<<font point-size="15">web</font>>];

}

$ COMPOSE_EXPERIMENTAL=false docker compose alpha generate --help | head -1
Usage:  docker compose alpha generate [OPTIONS] [CONTAINERS...]
```

The experimental commands still run. The v5.5.1 binary does not contain the string `COMPOSE_EXPERIMENTAL` on its own at all: the `COMPOSE_*` names it contains are the ones in this lesson, plus `COMPOSE_EXPERIMENTAL_GIT_REMOTE`, `COMPOSE_EXPERIMENTAL_OCI_REMOTE` and `COMPOSE_EXPERIMENTAL_WATCH_TAR`, which each switch off one feature.

### The v1 variables

The docs list six variables that (from the docs) "have no effect in Compose V2": `COMPOSE_API_VERSION` (use `DOCKER_API_VERSION`), `COMPOSE_HTTP_TIMEOUT`, `COMPOSE_TLS_VERSION`, `COMPOSE_FORCE_WINDOWS_HOST`, `COMPOSE_INTERACTIVE_NO_CLI` and `COMPOSE_DOCKER_CLI_BUILD` (use `DOCKER_BUILDKIT`; `DOCKER_BUILDKIT=0` selects the classic builder). Old scripts still set them; they can be deleted.

## Which daemon Compose talks to

Compose is a plugin of the Docker CLI and connects the way `docker` does: `-H`/`DOCKER_HOST`, then `--context`/`DOCKER_CONTEXT`, then the current context.

```console runnable
$ DOCKER_HOST=unix:///nope.sock docker compose ps; echo "exit $?"
failed to connect to the docker API at unix:///nope.sock; check if the path is correct and if the daemon is running: dial unix /nope.sock: connect: no such file or directory
exit 1
$ DOCKER_HOST=unix:///nope.sock docker compose config --services; echo "exit $?"
web
exit 0
$ docker -H unix:///var/run/docker.sock compose ls -a
NAME                STATUS              CONFIG FILES
$ docker context ls
NAME        DESCRIPTION                               DOCKER ENDPOINT               ERROR
default *   Current DOCKER_HOST based configuration   unix:///var/run/docker.sock   
$ DOCKER_CONTEXT=nope docker compose ls; echo "exit $?"
Failed to initialize: unable to resolve docker endpoint: context "nope": context not found: open /home/learner/.docker/contexts/meta/ca3704aa0b06f5954c79ee837faa152d84d6b2d42838f0637a15eda8337dbdce/meta.json: no such file or directory
exit 1
$ docker context create lab --docker host=unix:///var/run/docker.sock && docker --context lab compose up -d 2>&1 | tail -1 && DOCKER_CONTEXT=lab docker compose ps --format "{{.Name}}"; docker compose down 2>&1 | tail -1; docker context rm lab
lab
Successfully created context "lab"
 Container menu-web-1 Started 
menu-web-1
 Network menu_default Removed 
lab
```

- `config` never contacts the daemon, so it works with a wrong `DOCKER_HOST`.
- The global `docker` flags `-H` and `--context` go before `compose`: `docker --context lab compose up`.
- A context that does not exist fails before Compose starts (`Failed to initialize`). The long folder name is the SHA-256 of the context's name: that is how the CLI stores contexts.

## Every variable, in one table

| Variable | What it does in v5.5.1 | From `.env`? |
| --- | --- | --- |
| `COMPOSE_PROJECT_NAME` | project name, below `-p` | yes |
| `COMPOSE_FILE` | files to read, like repeated `-f` | yes |
| `COMPOSE_PATH_SEPARATOR` | separator in `COMPOSE_FILE` (`:` or `;` by default) | yes |
| `COMPOSE_PROFILES` | profiles to enable, comma-separated | yes |
| `COMPOSE_ENV_FILES` | env files when there is no `--env-file` | no |
| `COMPOSE_DISABLE_ENV_FILE` | skip the automatic `.env` | yes, and it switches off the very `.env` it is in |
| `COMPOSE_PROGRESS` | `--progress` default | no |
| `COMPOSE_ANSI` | `--ansi` when the flag is absent | yes |
| `NO_COLOR` | non-empty: no colour | not a `COMPOSE_*` key, so no |
| `COMPOSE_STATUS_STDOUT` | the two project-wide messages go to stdout, `tty` display only | no |
| `COMPOSE_PARALLEL_LIMIT` | `--parallel` when the flag is absent | yes |
| `COMPOSE_IGNORE_ORPHANS` | no orphan warning; conflicts with removing them | yes |
| `COMPOSE_REMOVE_ORPHANS` | `--remove-orphans` for `up` and `down` | `up` only |
| `COMPOSE_COMPATIBILITY` | v1 names with `_` (not in the docs' list) | yes |
| `COMPOSE_MENU` | the menu of an attached `up` on a terminal | yes |
| `COMPOSE_EXPERIMENTAL_GIT_REMOTE` | `false` refuses git addresses in `-f` | no |
| `COMPOSE_CONVERT_WINDOWS_PATHS` | `C:\…` to `/c/…`, only in a Windows build | yes |
| `COMPOSE_EXPERIMENTAL` | nothing: not read | n/a |


## Practice

```command
id: git-branch-folder
question: "Print the Compose model (`config`) of the Compose file in the folder `deploy` of the branch `release` of `https://git.example.com/shop.git`."
accept:
  - docker compose -f https://git.example.com/shop.git#release:deploy config
  - docker compose --file https://git.example.com/shop.git#release:deploy config
  - docker compose -f "https://git.example.com/shop.git#release:deploy" config
pattern: '^docker compose (-f|--file)[ =]"?https://git\.example\.com/shop\.git#release:deploy"? config$'
```

```task
id: env-driven-project
title: Configure a project with `.env` alone
goal: |
  `~/lab/m08/cfg` has no `compose.yaml`. The project's files are `conf/base.yaml` (service `web`) and `conf/extra.yaml` (service `worker`). A container from an older version of the project, `billing-legacy-1`, is still running.

  1. Create `~/lab/m08/cfg/.env` so that `docker compose` run in `~/lab/m08/cfg` **with no flags** reads both files and names the project **`billing`**.
  2. Start `web` and `worker`, and remove the `legacy` container, with one `docker compose up`.
setup: |
  docker compose -p billing down -v --remove-orphans >/dev/null 2>&1
  rm -rf /home/learner/lab/m08/cfg /home/learner/lab/m08/cfg-old && mkdir -p /home/learner/lab/m08/cfg/conf /home/learner/lab/m08/cfg-old
  printf 'services:\n  web:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n' > /home/learner/lab/m08/cfg/conf/base.yaml
  printf 'services:\n  worker:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n' > /home/learner/lab/m08/cfg/conf/extra.yaml
  printf 'services:\n  legacy:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n' > /home/learner/lab/m08/cfg-old/compose.yaml
  docker compose -p billing -f /home/learner/lab/m08/cfg-old/compose.yaml up -d >/dev/null 2>&1
hints:
  - "`COMPOSE_FILE` lists the files, separated by `:` on Linux. `COMPOSE_PROJECT_NAME` names the project. Both work from `.env` in the current folder."
  - "`legacy` is an orphan of project `billing`: `up --remove-orphans` removes it."
checks:
  - name: "`docker compose config` names the project billing"
    run: cd /home/learner/lab/m08/cfg && docker compose config 2>&1 | head -1
    expect: "name: billing"
  - name: Both files are read
    run: cd /home/learner/lab/m08/cfg && docker compose config --services 2>&1 | sort | xargs
    expect: web worker
  - name: web and worker run, and legacy is gone
    run: "docker ps -a --filter label=com.docker.compose.project=billing --format '{{.Label \"com.docker.compose.service\"}} {{.State}}' | sort | xargs"
    expect: web running worker running
solution: |
  cd /home/learner/lab/m08/cfg
  printf 'COMPOSE_FILE=conf/base.yaml:conf/extra.yaml\nCOMPOSE_PROJECT_NAME=billing\n' > .env
  docker compose up -d --remove-orphans
```

```exercise
id: fix-compose-dotenv
title: Fix a project's `.env`
prompt: |
  With this `.env`, every `docker compose` command in `~/lab/m08/ex2` fails. Fix the file so that, with no flags, Compose reads `compose.yaml` and `jobs.yaml`, names the project `reports`, and `docker compose up` does not warn about `reports-legacy-1`, a container left by an older version, which must keep running.
file: /home/learner/lab/m08/ex2/.env
lang: shell
starter: |
  COMPOSE_PROJECT_NAME=Reports
  COMPOSE_FILE=compose.yaml;jobs.yaml
before: |
  docker compose -p reports down -v --remove-orphans >/dev/null 2>&1
  mkdir -p /home/learner/lab/m08/ex2 /home/learner/lab/m08/ex2-old
  printf 'services:\n  api:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n' > /home/learner/lab/m08/ex2/compose.yaml
  printf 'services:\n  jobs:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n' > /home/learner/lab/m08/ex2/jobs.yaml
  printf 'services:\n  legacy:\n    image: busybox:1.37\n    command: ["sleep", "infinity"]\n    init: true\n' > /home/learner/lab/m08/ex2-old/compose.yaml
  docker compose -p reports -f /home/learner/lab/m08/ex2-old/compose.yaml up -d >/dev/null 2>&1
checks:
  - name: The project is named reports
    run: cd /home/learner/lab/m08/ex2 && docker compose config 2>&1 | head -1
    expect: "name: reports"
  - name: Both files are read
    run: cd /home/learner/lab/m08/ex2 && docker compose config --services 2>&1 | sort | xargs
    expect: api jobs
  - name: up succeeds without an orphan warning
    run: 'cd /home/learner/lab/m08/ex2 && out=$(docker compose up -d 2>&1); echo "exit $? orphan warnings $(echo "$out" | grep -c orphan)"'
    expect: exit 0 orphan warnings 0
  - name: reports-legacy-1 still runs
    run: "docker inspect -f '{{.State.Status}}' reports-legacy-1 2>&1"
    expect: running
solution: |
  COMPOSE_PROJECT_NAME=reports
  COMPOSE_FILE=compose.yaml:jobs.yaml
  COMPOSE_IGNORE_ORPHANS=true
```

```mistakes Common mistakes
- **Running Compose from a sub-folder and forgetting a `.env` there.** Without `-f`, the current folder's `.env` is read first and beats the project's own `.env`.
- **Keeping both `compose.yaml` and `docker-compose.yml`.** Only `compose.yaml` is read; the other is ignored with a warning that is easy to miss.
- **Expecting `--project-directory` to be where the search starts and stops.** It starts there and goes up to `/`, and it may find a file in a parent folder.
- **Writing `repo.git@main` as in the reference.** Use `repo.git#main`; `@main` becomes part of the repository path, or makes the address a local path.
- **Deploying from a git branch and expecting the same files next time.** Every run asks the server; pin a full commit ID, which also works offline.
- **Adding `--env-file prod.env` and expecting `.env` too.** Any `--env-file` replaces `.env`; list `.env` as well if you want both.
- **Putting `COMPOSE_PROGRESS`, `COMPOSE_ENV_FILES`, `COMPOSE_STATUS_STDOUT` or `COMPOSE_EXPERIMENTAL_GIT_REMOTE` in `.env`.** They are read before `.env`, or `.env` is skipped, so they do nothing there. `COMPOSE_REMOVE_ORPHANS` works there for `up` only.
- **Expecting `COMPOSE_STATUS_STDOUT` to move the progress to stdout.** It moves two messages, on a terminal only.
- **Using `--parallel 1` to stop containers one by one.** It limits pulls, pushes, image removal and classic builds, nothing else.
- **Trusting a dry run's last lines, or looking for a `DRY-RUN` marker.** There is no marker, and steps after a pretended change can report errors a real run would not have.
- **Forgetting `--all-resources` on `down`.** Networks and volumes created with it are left behind by a plain `down -v`.
- **Setting `COMPOSE_CONVERT_WINDOWS_PATHS` or `COMPOSE_EXPERIMENTAL` on Linux or macOS.** Neither does anything there in v5.5.1.
```
