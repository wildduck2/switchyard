---
id: bake-files-and-targets
title: Bake files, targets and groups
summary: "Long `docker build` commands belong in a file. Learn how `docker buildx bake` reads targets and groups from an HCL file, which files it finds by itself and how they merge, how to preview a build with `--print` and `--list`, how a Compose file becomes Bake targets, and why Bake asks before it reads or writes outside your project."
minutes: 14
objectives:
  - Write a `docker-bake.hcl` with targets and groups, and build all or some of them
  - Preview what Bake will build with `--print` and `--list`
  - Know which files Bake reads by default, and how several files merge
  - Build a Compose file's services with Bake, and add Bake-only settings with `x-bake`
  - Grant Bake access outside the working directory with `--allow`
sources:
  - title: Bake
    url: https://docs.docker.com/build/bake/
  - title: Bake targets
    url: https://docs.docker.com/build/bake/targets/
  - title: Bake file reference
    url: https://docs.docker.com/build/bake/reference/
  - title: Building with Bake from a Compose file
    url: https://docs.docker.com/build/bake/compose-file/
resources:
  - title: "docker buildx bake"
    url: https://docs.docker.com/reference/cli/docker/buildx/bake/
    kind: reference
    note: "Every flag of the command: files, --print, --list, --set, --allow, --load and --push."
  - title: "Introduction to Bake"
    url: https://docs.docker.com/build/bake/introduction/
    kind: guide
    note: "The same ideas from Docker's side, from a first target to groups and variables."
  - title: "HCL native syntax specification"
    url: https://github.com/hashicorp/hcl/blob/main/hclsyntax/spec.md
    kind: spec
    note: "The language Bake files are written in: blocks, attributes, expressions and templates."
---

## Builds in a file

A project with two images needs two build commands, each with its own options:

```sh runnable
docker build -t bake/app:1 --build-arg MSG="hello from bake" app
docker build -t bake/api:1 --target release api
```

**Bake** puts them in a file. `docker-bake.hcl`, in HCL, the language of Terraform:

```hcl
group "default" {
  targets = ["app", "api"]
}

target "app" {
  context = "app"
  tags    = ["bake/app:1"]
  args = {
    MSG = "hello from bake"
  }
}

target "api" {
  context = "api"
  target  = "release"
  tags    = ["bake/api:1"]
}
```

A **target** is one build. A **group** names several targets, and `default` is the one Bake builds when you name none. `docker buildx bake`, or its shorthand `docker bake`, then does both builds at once, on one builder, and the progress prefixes each step with its target:

```console runnable
$ docker buildx bake --progress=plain
#8 [app 2/2] RUN echo "hello from bake" > /msg
#9 [api base 2/2] RUN echo base > /msg
…
$ docker run --rm bake/app:1
hello from bake
```

A target's attributes are the options of `docker build`:

| Attribute | `docker build` option |
| --- | --- |
| `context` | the context path, `.` if not set |
| `dockerfile` | `-f`, relative to the context, `Dockerfile` if not set |
| `tags` | `-t`, a list |
| `args` | `--build-arg`, a map |
| `target` | `--target` |
| `platforms` | `--platform`, a list |
| `output` | `-o`, a list |
| `cache-from`, `cache-to` | `--cache-from`, `--cache-to`, lists |
| `contexts` | `--build-context`, a map |
| `secret`, `ssh`, `labels`, `no-cache`, `pull` | the options of the same name |
| `dockerfile-inline` | a whole Dockerfile, written in the Bake file |
| `description` | none: a line for `--list` |
| `annotations` | `--annotation`, a list |
| `no-cache-filter` | `--no-cache-filter`, a list of stage names |
| `shm-size` | `--shm-size` |
| `ulimits` | `--ulimit`, a list |
| `extra-hosts` | `--add-host`, a map |
| `entitlements` | `--allow`, a list |
| `resources` | none: `memory`, `memory-swap`, `cpu-quota`, `cpu-period`, `cpu-shares`, `cpuset-cpus`, `cpuset-mems` |
| `policy` | none: extra Rego files for the build policy |

```diagram bake-files
```

The lower half of that table is worth seeing resolved, because the shapes differ and `--print` is the only thing that will tell you whether you guessed right:

```console runnable
$ docker buildx bake --print app
#1 [internal] load local bake definitions
#1 reading docker-bake.hcl 342B / 342B done
#1 DONE 0.0s
{
  "group": {
    "default": {
      "targets": [
        "app"
      ]
    }
  },
  "target": {
    "app": {
      "annotations": [
        "org.opencontainers.image.authors=lab"
      ],
      "context": ".",
      "dockerfile": "Dockerfile",
      "tags": [
        "lab/bkf:1"
      ],
      "no-cache-filter": [
        "base"
      ],
      "shm-size": "128m",
      "ulimits": [
        "nofile=1024:2048"
      ],
      "resources": {
        "memory": "512m",
        "cpu-quota": 50000
      },
      "extra-hosts": {
        "my_hostname": "10.0.0.9"
      }
    }
  }
}
```

Three of those repay a closer look.

- **`extra-hosts` is a map**, `{"my_hostname": "10.0.0.9"}`, where the flag is `--add-host my_hostname:10.0.0.9`. The colon becomes the `=` of HCL.
- **`ulimits` is a list of strings**, in the flag's own `name=soft:hard` spelling. The hard limit is optional, and a value with no colon stays as written: `ulimits = ["nofile=1024"]` prints back as `"nofile=1024"`, and the daemon reads it as both limits.
- **`resources` is a block of its own**, with no single flag behind it. `cpu-quota` is in microseconds per period, so `50000` against the default period of 100000 is half a CPU.

`entitlements` is the Bake file's `--allow`, and the one field here that loosens what a build may do:

```console runnable
$ docker buildx bake -f e.hcl --print app
{
  "group": {
    "default": {
      "targets": [
        "app"
      ]
    }
  },
  "target": {
    "app": {
      "context": ".",
      "dockerfile": "Dockerfile",
      "entitlements": [
        "security.insecure"
      ]
    }
  }
}
```

Writing it in the file does not grant it. The builder must also have been created with `--allow security.insecure`, and a file-granted entitlement that reaches outside the project still prompts, which is the behaviour the `--allow=fs.read` error later in this module shows.

`policy` is expanded rather than passed through, which is the clearest sign that `--print` resolves rather than echoes:

```console runnable
$ docker buildx bake -f p.hcl --print app
      "policy": [
        {
          "Files": [
            {
              "Filename": "extra.rego",
              "Data": null
            }
          ],
          "Reset": false,
          "Disabled": false,
          "Strict": null,
          "LogLevel": null
        }
      ]
```

`extra.rego` does not exist here, and `--print` neither read it nor complained: `Data` is `null` because nothing has been loaded yet. The three nulls are "not set", distinct from `false` — `Reset` and `Disabled` were defaulted, `Strict` and `LogLevel` were not.

### An attribute Bake does not know is dropped

This is the one to carry away, because nothing announces it:

```console runnable
$ cat bad.hcl
target "app" {
  context     = "."
  nosuchfield = "x"
}
$ docker buildx bake -f bad.hcl --print app
{
  "group": {
    "default": {
      "targets": [
        "app"
      ]
    }
  },
  "target": {
    "app": {
      "context": ".",
      "dockerfile": "Dockerfile"
    }
  }
}
$ echo $?
0
```

`nosuchfield` is gone and the exit status is `0`. There is no warning, on either stream. So a misspelled attribute — `annotation` for `annotations`, `extra-host` for `extra-hosts`, `ulimit` for `ulimits` — is not an error that stops you; it is a setting that silently does nothing, and the build succeeds while ignoring what you asked for. `--print` is how you find out, and it is worth running after any edit to a target: if the attribute you just wrote is not in the output, Bake did not take it.

## Running Bake

| Command | Does |
| --- | --- |
| `docker buildx bake` | builds the `default` group |
| `docker buildx bake app` | builds one target; several names build several, and a group name builds its targets |
| `docker buildx bake --print app` | prints the resolved definition as JSON, and builds nothing |
| `docker buildx bake --list targets` | lists targets and groups, with their `description` |
| `docker buildx bake --load` or `--push` | adds that output to every target it builds |
| `docker buildx bake --check` | runs the build checks of every target, and exits 1 on a warning |

`--print` is the way to see what Bake will do, after every file, variable and override is applied. `dockerfile` appears even where the file never set it:

```console runnable
$ docker buildx bake --print api 2>/dev/null
{
  "group": {
    "default": {
      "targets": [
        "api"
      ]
    }
  },
  "target": {
    "api": {
      "context": "api",
      "dockerfile": "Dockerfile",
      "tags": [
        "bake/api:1"
      ],
      "target": "release"
    }
  }
}
$ docker buildx bake nope
ERROR: failed to find target nope
```

A group can list other groups, so `default` can be `["all"]` and `all` the targets.

```quiz
id: print
question: How do you see the tags, arguments and platforms Bake will use for the target `web`, without building it?
options:
  - "`docker buildx bake --dry-run web`"
  - text: "`docker buildx bake --print web`"
    correct: true
  - "`docker buildx bake --list web`"
  - "`docker buildx inspect web`"
explain: "`--print` resolves every file, variable and override and prints the result as JSON. `--list targets` only names the targets."
```

## Which files Bake reads

Without `-f`, Bake reads **every one** of these it finds in the working directory, in this order, and merges them:

1. `compose.yaml`, `compose.yml`, `docker-compose.yml`, `docker-compose.yaml`
2. `docker-bake.json`, `docker-bake.hcl`
3. `docker-bake.override.json`, `docker-bake.override.hcl`

A target defined in two files is merged: the later file's attributes win, and the rest are kept. With a `docker-bake.override.hcl` of only

```hcl
target "app" {
  tags = ["bake/app:override"]
}
```

the `app` target keeps its context and argument and gets the new tag:

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c .target.app
{"context":"app","dockerfile":"Dockerfile","args":{"MSG":"hello from bake"},"tags":["bake/app:override"]}
```

That makes the override file the place for changes one machine needs and nobody commits. `-f` replaces the search: only the named files are read, merged in the order given. A CI job can add its own file on top with `-f docker-bake.hcl -f ci.hcl`.

```quiz
id: override
question: "`docker-bake.hcl` gives the target `app` a context, an argument and the tag `app:dev`. `docker-bake.override.hcl` gives `app` only the tag `app:local`. What does `docker buildx bake app` build?"
options:
  - The override replaces the whole target, so it builds `.` tagged `app:local`
  - text: The context and argument from `docker-bake.hcl`, tagged `app:local`
    correct: true
  - Both tags, `app:dev` and `app:local`
  - It fails, because `app` is defined twice
explain: Files merge per attribute. The later file's `tags` replaces the earlier one, and everything else stays.
```

## From a Compose file

A Compose file is a Bake file too. Every service with a `build` section becomes a target named after the service, its `image` becomes the tag, and services without `build` are skipped. With only a Compose file, the `default` group holds every service Bake can build:

```yaml
services:
  web:
    build:
      context: app
      args:
        MSG: from compose
      x-bake:
        platforms:
          - linux/amd64
          - linux/arm64
        tags:
          - bake/web:1
          - bake/web:latest
    image: bake/web:1
  db:
    image: postgres:17
```

`x-bake` holds Bake attributes that Compose has no field for, such as several platforms or tags. Compose ignores it:

```console runnable
$ docker buildx bake -f compose.yaml --print 2>/dev/null | jq -c .target.web
{"context":"app","dockerfile":"Dockerfile","args":{"MSG":"from compose"},"tags":["bake/web:1","bake/web:latest"],"platforms":["linux/amd64","linux/arm64"]}
```

When a `compose.yaml` and a `docker-bake.hcl` sit side by side, both are read. The services become targets, but the HCL file's `default` group decides what a plain `docker buildx bake` builds.

## Outside the working directory

Bake does not read or write outside the working directory unless you allow it. A target whose context is `~/lab/outside`, run from `~/lab/bake`:

```console runnable
$ docker buildx bake -f /tmp/o.hcl out
#0 building with "default" instance using docker driver

#1 [internal] load local bake definitions
#1 reading /tmp/o.hcl 49B / 49B done
#1 DONE 0.0s
Your build is requesting privileges for following possibly insecure capabilities:

 - Read access to path ../outside

Pass "--allow=fs.read=../outside" to grant requested privileges.

Your full command with requested privileges:

docker buildx bake --allow=fs.read=../outside -f /tmp/o.hcl out

To disable filesystem entitlements checks, you can set BUILDX_BAKE_ENTITLEMENTS_FS=0 .

ERROR: additional privileges requested
$ echo $?
1
```

- The path it names is **`../outside`**, relative to the working directory, although the Bake file said `~/lab/outside`. The check is about where the build reads from in relation to where you ran it, so the message is phrased that way too.
- **It hands you the command.** `Your full command with requested privileges:` is the line to read first: Buildx has written out your own invocation with the one `--allow` it wants added, so granting the privilege is a copy rather than a guess about syntax.
- `--allow=fs.read=PATH` lets it read a context, a Dockerfile or a secret there.
- `--allow=fs.write=PATH` lets it write an `output` there, such as `type=local,dest=/tmp/out`.
- **`BUILDX_BAKE_ENTITLEMENTS_FS=0`** turns the check off for every path at once, and the message offers it. Granting the single path the build needs is the better answer; the variable is there for a build system that has already made that decision elsewhere.
- Nothing was built: the error is before the build, and the exit code is `1`.

The check exists because a Bake file can come from someone else, even from a Git URL, as the last lesson of this module shows. It should not be able to read your `~/.ssh` or write where it likes without you saying so.

```command
id: bake-one
question: Build only the target `api` from the Bake files in the current directory.
accept:
  - docker buildx bake api
  - docker bake api
pattern: '^docker (buildx )?bake api$'
```

```mistakes
- **Expecting `-f` to add to the default files.** It replaces them; name every file you want.
- **Committing `docker-bake.override.hcl`.** It is meant for one machine's changes.
- **Reading JSON from `--print` with the progress mixed in.** The progress goes to stderr; add `2>/dev/null`.
- **Expecting a Compose service without `build` to become a target.** Only services Bake can build do.
- **Setting `BUILDX_BAKE_ENTITLEMENTS_FS=0` to silence the `--allow` prompt.** Grant the one path the build needs instead.
```

## Practice

```task
id: first-bake
title: Two builds, one command
goal: |
  The button below creates `~/lab/bake` with the projects `app` and `api`. Write `~/lab/bake/docker-bake.hcl` so that a plain `docker buildx bake` there builds:

  - `app` as `bake/app:1`, with the build argument `MSG` set to `hello from bake`
  - the `release` stage of `api` as `bake/api:1`

  Then run it.
hints:
  - A `default` group with `targets = ["app", "api"]`, and one `target` block for each.
  - "`args = { MSG = \"hello from bake\" }` and `target = \"release\"`."
setup: |
  mkdir -p /home/learner/lab/bake/app /home/learner/lab/bake/api && cd /home/learner/lab/bake
  rm -f docker-bake.hcl docker-bake.override.hcl compose.yaml
  printf 'FROM alpine:3.22\nARG MSG=app\nRUN echo "$MSG" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  printf 'FROM alpine:3.22 AS base\nRUN echo base > /msg\nFROM base AS test\nRUN echo tested > /tested\nFROM base AS release\nCMD ["cat","/msg"]\n' > api/Dockerfile
  docker rmi bake/app:1 bake/api:1 >/dev/null 2>&1; true
checks:
  - name: The default group builds app and api
    run: cd /home/learner/lab/bake && docker buildx bake --print 2>/dev/null | jq -r '.group.default.targets | sort | join(" ")'
    expect: api app
  - name: bake/app:1 prints hello from bake
    run: docker run --rm bake/app:1
    expect: hello from bake
  - name: bake/api:1 is the release stage, without the test stage's file
    run: docker run --rm bake/api:1 sh -c 'cat /msg; test -e /tested && echo tested || echo untested'
    expect: |-
      base
      untested
solution: |
  cd /home/learner/lab/bake
  cat > docker-bake.hcl <<'EOF'
  group "default" {
    targets = ["app", "api"]
  }

  target "app" {
    context = "app"
    tags    = ["bake/app:1"]
    args = {
      MSG = "hello from bake"
    }
  }

  target "api" {
    context = "api"
    target  = "release"
    tags    = ["bake/api:1"]
  }
  EOF
  docker buildx bake
  cd ~
```

```exercise
id: compose-x-bake
title: More than Compose can say
prompt: |
  This Compose file builds `web` as `bake/web:1`. Keep that, and with `x-bake` make Bake also build it for **linux/amd64 and linux/arm64** and tag it **`bake/web:1` and `bake/web:latest`**. `docker compose` must still read the file.

  The checker prints the file's `web` target with Bake, builds it, and runs `bake/web:latest`.
file: /home/learner/lab/bake/compose/compose.yaml
lang: yaml
starter: |
  services:
    web:
      build:
        context: app
        args:
          MSG: from compose
      image: bake/web:1
    db:
      image: postgres:17
lint:
  - name: The build section has an x-bake block
    match: '^\s+x-bake:'
before: |
  mkdir -p /home/learner/lab/bake/compose/app && cd /home/learner/lab/bake/compose
  printf 'FROM alpine:3.22\nARG MSG=app\nRUN echo "$MSG" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  docker rmi bake/web:1 bake/web:latest >/dev/null 2>&1; true
checks:
  - name: Bake builds web for linux/amd64 and linux/arm64, as bake/web:1 and bake/web:latest
    run: cd /home/learner/lab/bake/compose && docker buildx bake -f compose.yaml --print web 2>/dev/null | jq -r '.target.web | (.platforms | sort | join(" ")), (.tags | sort | join(" "))'
    expect: |-
      linux/amd64 linux/arm64
      bake/web:1 bake/web:latest
  - name: docker compose still reads the file
    run: cd /home/learner/lab/bake/compose && docker compose config --services | sort | paste -sd' '
    expect: db web
  - name: The build works, and bake/web:latest prints from compose
    run: cd /home/learner/lab/bake/compose && docker buildx bake -f compose.yaml web >/dev/null 2>&1 && docker run --rm bake/web:latest
    expect: from compose
solution: |
  services:
    web:
      build:
        context: app
        args:
          MSG: from compose
        x-bake:
          platforms:
            - linux/amd64
            - linux/arm64
          tags:
            - bake/web:1
            - bake/web:latest
      image: bake/web:1
    db:
      image: postgres:17
```
