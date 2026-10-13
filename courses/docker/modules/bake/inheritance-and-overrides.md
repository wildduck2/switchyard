---
id: inheritance-and-overrides
title: Inheritance and overrides
summary: "Targets in one project share most of their settings. Learn how `inherits` copies settings from other targets and how maps and lists merge, how a later file or `--set` changes a target without editing the Bake file, and in which order all of it is applied."
minutes: 22
objectives:
  - Share settings between targets with `inherits`, and predict how maps and lists merge
  - Hide helper targets from `--list` with a leading `_`
  - Change targets from the command line with `--set`, patterns and `+=`
  - Add a CI file that changes a shared target for every target that inherits it
  - Know the order in which inherited targets, files and `--set` apply
sources:
  - title: Inheritance in Bake
    url: https://docs.docker.com/build/bake/inheritance/
  - title: Overriding configurations
    url: https://docs.docker.com/build/bake/overrides/
  - title: Bake file reference
    url: https://docs.docker.com/build/bake/reference/
resources:
  - title: "docker buildx bake --set"
    url: https://docs.docker.com/reference/cli/docker/buildx/bake/#set
    kind: reference
    note: "Every key --set accepts, with patterns and the += form."
  - title: "Bake targets"
    url: https://docs.docker.com/build/bake/targets/
    kind: guide
    note: "Targets, groups and how a target is named on the command line."
---

## Shared settings

Two targets that need the same arguments and labels can take them from a third:

```hcl
target "_common" {
  args = {
    MSG  = "common"
    MODE = "prod"
  }
  labels = {
    "org.opencontainers.image.source" = "https://example.com/repo"
  }
  tags = ["common:1"]
}

target "app" {
  inherits = ["_common"]
  context  = "app"
  args = {
    MSG = "app"
  }
  tags = ["inh/app:1"]
}

target "api" {
  inherits = ["_common"]
  context  = "api"
}
```

`inherits` copies every attribute of the named targets, then the target's own attributes go on top:

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c '.target.app | {args, labels, tags}'
{"args":{"MODE":"prod","MSG":"app"},"labels":{"org.opencontainers.image.source":"https://example.com/repo"},"tags":["inh/app:1"]}
$ docker buildx bake --print api 2>/dev/null | jq -c '.target.api | {args, tags}'
{"args":{"MODE":"prod","MSG":"common"},"tags":["common:1"]}
```

| Attribute kind | Examples | The target's own value |
| --- | --- | --- |
| map | `args`, `labels`, `contexts` | is added **key by key**: `app` keeps `MODE` and replaces `MSG` |
| list | `tags`, `platforms`, `cache-to`, `output` | **replaces** the inherited list |
| single value | `context`, `dockerfile`, `target` | replaces the inherited value |

So `api` above is tagged `common:1`, which is rarely what anyone wants: shared targets should leave `tags` out.

A name starting with `_` is only a convention, but a useful one: `--list targets` leaves such targets out, so nobody builds `_common` by accident. It can still be named, and it builds like any target.

```console runnable
$ docker buildx bake --list targets 2>/dev/null
TARGET  DESCRIPTION
api
app
```

A group shows up in the list too, with its targets as the description, and for a script `--list type=targets,format=json` gives the same list as JSON. Adding `group "all" { targets = ["app", "api"] }` to the file above:

```console runnable
$ docker buildx bake --list targets 2>/dev/null
TARGET  DESCRIPTION
all     api, app
api
app
$ docker buildx bake --list type=targets,format=json 2>/dev/null
[
  {
    "name": "all",
    "description": "api, app",
    "group": true
  },
  {
    "name": "api"
  },
  {
    "name": "app"
  }
]
```

- The group sorts in with the targets by name, and its **description is its target list**, which is where a group's description would otherwise go.
- In the JSON, a group is marked **`"group": true`**, and a plain target has no such key rather than `false`. A target with no description has no `description` key either, which is why `api` and `app` are a single key each.
- `_common` is absent from both, as it is from the table.

A `null` does **not** remove an inherited value:

```console runnable
$ cat null.hcl
target "app" {
  args = { MODE = null }
  tags = null
}
$ docker buildx bake -f docker-bake.hcl -f null.hcl --print app | jq -c '.target.app | {args, tags}'
{"args":{"MODE":"prod","MSG":"app"},"tags":["inh/app:1"]}
```

`MODE` is still `prod` and the tags are still there. A `null` is not "no value", it is "nothing to say about this key", which is what a merge of two maps does with it. To stop inheriting something, take it out of the shared target.

```quiz
id: merge
question: "`_common` has `args = { MODE = \"prod\", MSG = \"common\" }` and `tags = [\"common:1\"]`. `app` inherits it and sets `args = { MSG = \"app\" }` and `tags = [\"app:1\"]`. What does `app` end up with?"
options:
  - "`args = { MSG = \"app\" }` and `tags = [\"app:1\"]`: the target's own attributes replace inherited ones"
  - text: "`args = { MODE = \"prod\", MSG = \"app\" }` and `tags = [\"app:1\"]`"
    correct: true
  - "`args = { MODE = \"prod\", MSG = \"app\" }` and `tags = [\"common:1\", \"app:1\"]`"
  - "`args = { MODE = \"prod\", MSG = \"common\" }` and `tags = [\"app:1\"]`"
explain: Maps merge key by key and the target's own keys win. Lists are replaced whole.
```

## Several parents

`inherits` takes a list. The targets are applied in order, so a later one wins where two set the same key:

```hcl
target "a" {
  args = { X = "a", A = "a" }
  tags = ["a:1"]
}

target "b" {
  args = { X = "b", B = "b" }
  tags = ["b:1"]
}

target "ab" {
  inherits = ["a", "b"]
  context  = "app"
}
```

```console runnable
$ docker buildx bake --print ab 2>/dev/null | jq -c '.target.ab | {args, tags}'
{"args":{"A":"a","B":"b","X":"b"},"tags":["b:1"]}
```

Swap the order and the two contested keys swap with it, while the uncontested ones do not move:

```console runnable
$ docker buildx bake -f multi.hcl --print ba | jq -c '.target.ba | {args, tags}'
{"args":{"A":"a","B":"b","X":"a"},"tags":["a:1"]}
```

`A` and `B` are in both results because no one competes for them; `X` and `tags` follow whichever parent is last. Inheritance chains too — a target that inherits `ab` gets everything `ab` got, and can add to it:

```console runnable
$ docker buildx bake -f multi.hcl --print chain | jq -c '.target.chain | {args, tags}'
{"args":{"A":"a","B":"b","C":"c","X":"b"},"tags":["b:1"]}
```

A missing parent stops Bake before anything is built:

```console runnable
$ docker buildx bake -f nope.hcl --print x
#1 DONE 0.0s
ERROR: failed to find target nope
```

`inherits` can hold a variable, so one setting picks a whole group of attributes:

```hcl
variable "PROFILE" {
  default = "_prod"
}

target "_prod" {
  args = { MODE = "prod" }
}

target "_dev" {
  args = { MODE = "dev" }
}

target "app" {
  inherits = [PROFILE]
  context  = "app"
}
```

```console runnable
$ docker buildx bake -f prof.hcl --print app | jq -c '.target.app.args'
{"MODE":"prod"}
$ PROFILE=_dev docker buildx bake -f prof.hcl --print app | jq -c '.target.app.args'
{"MODE":"dev"}
```

One variable, and a whole block of attributes changes with it. This is the readable alternative to a `MODE` variable threaded through every target that needs it.

## From the command line: `--set`

`--set` changes a target for one run, without touching any file. The form is `target.key=value`, with a third part for a key inside a map:

```console runnable
$ docker buildx bake --set app.args.MODE=debug --set app.tags=inh/app:dbg --print app 2>/dev/null | jq -c '.target.app | {args, tags}'
{"args":{"MODE":"debug","MSG":"app"},"tags":["inh/app:dbg"]}
```

| Form | Does |
| --- | --- |
| `app.args.MODE=debug` | sets one argument; `labels.KEY` and `contexts.NAME` work the same way |
| `app.tags=x:1` | replaces the list with one value |
| `app.tags=x:2`, given twice | the second adds to the first: `--set app.tags=x:1 --set app.tags=x:2` gives `["x:1","x:2"]` |
| `app.tags+=x:2` | adds to the list from the file |
| `*.platform=linux/arm64` | every target; `a*` every target whose name starts with `a` |
| `app.no-cache=true`, `app.output=type=docker` | any other key, such as `pull`, `dockerfile`, `context`, `cache-to` |

Each row of that table is one `--print` away from being a fact rather than a claim:

```console runnable
$ docker buildx bake --set app.tags=x:1 --set app.tags=x:2 --print app | jq -c '.target.app.tags'
["x:1","x:2"]
$ docker buildx bake --set app.tags+=x:2 --print app | jq -c '.target.app.tags'
["inh/app:1","x:2"]
$ docker buildx bake --set app.no-cache=true --set app.output=type=docker --print app | jq -c '.target.app | {"no-cache": .["no-cache"], output}'
{"no-cache":true,"output":[{"type":"docker"}]}
```

Two `--set` for the same list add up; `+=` adds to what the file already had. The difference is which list you are adding to, and `--print` is how you tell them apart without a build.

The patterns match on the name, as a glob and not a prefix rule:

```console runnable
$ for pat in 'app*' 'api*' 'a*'; do docker buildx bake --set "$pat.args.MODE=hit" --print all | jq -c '[.target | to_entries[] | {(.key): .value.args.MODE}]'; done
[{"api":"prod"},{"app":"hit"}]
[{"api":"hit"},{"app":"prod"}]
[{"api":"hit"},{"app":"hit"}]
$ docker buildx bake --set '*.platform=linux/arm64' --print all | jq -c '[.target | to_entries[] | {(.key): .value.platforms}]'
[{"api":["linux/arm64"]},{"app":["linux/arm64"]}]
```

The targets that do not match keep the file's value, `prod`, which is the proof that the pattern was applied and not simply ignored.

Three details, each of which announces itself:

```console runnable
$ docker buildx bake --set app.platforms=linux/arm64 --print app
ERROR: unknown key: platforms
$ docker buildx bake --set app.args+=X=1 --print app
ERROR: invalid key app.args+, args requires name
$ docker buildx bake --set all.args.MODE=x --print all
ERROR: could not find any target matching 'all'
```

- The key for platforms is **`platform`**, singular, even though the value is a list and `--print` shows it back as `platforms`.
- `+=` works on lists only; a map needs the key named, `app.args.X=1`.
- The pattern matches targets, not groups — `all` here is a group. `*` reaches the same targets:

```console runnable
$ docker buildx bake --set '*.args.MODE=x' --print all | jq -c '[.target | to_entries[] | {(.key): .value.args.MODE}]'
[{"api":"x"},{"app":"x"}]
```

`--set` on a shared target reaches every target that inherits it, but not a key a target sets itself:

```console runnable
$ docker buildx bake --set _common.args.MODE=fromset --print all | jq -c '[.target | to_entries[] | {(.key): .value.args}]'
[{"api":{"MODE":"fromset","MSG":"common"}},{"app":{"MODE":"fromset","MSG":"app"}}]
$ docker buildx bake --set _common.args.MSG=fromset --print all | jq -c '[.target | to_entries[] | {(.key): .value.args.MSG}]'
[{"api":"fromset"},{"app":"app"}]
```

`MODE` reached both, because neither target sets it. `MSG` reached `api` and stopped at `app`, which has its own. The order in "The whole order" below is why: `--set` on `_common` is still only step 1 of four for `app`, and `app`'s own block is step 2.

```quiz
id: set-platform
question: "Which command builds every target in the default group for linux/arm64, whatever the Bake file says?"
options:
  - "`docker buildx bake --set default.platform=linux/arm64`"
  - "`docker buildx bake --set '*.platforms=linux/arm64'`"
  - text: "`docker buildx bake --set '*.platform=linux/arm64'`"
    correct: true
  - "`docker buildx bake --platform linux/arm64`"
explain: "`*` matches every target, and the key is `platform`. `default` is a group, which `--set` does not match, and `platforms` is an unknown key."
```

## Files over files

A target defined in a later file is merged into the same target from earlier files, attribute by attribute. That is how a CI file changes a project without copying it. With this `ci.hcl`:

```hcl
variable "SHA" {
  default = "unknown"
}

target "_common" {
  args = {
    MODE = "ci"
  }
  labels = {
    "org.opencontainers.image.revision" = SHA
  }
}

target "app" {
  tags = ["ci/app:${SHA}"]
}
```

`docker buildx bake -f docker-bake.hcl -f ci.hcl` changes `_common`, so every target that inherits it builds with `MODE=ci` and the revision label, and only `app` gets a new tag:

```console runnable
$ SHA=abc123 docker buildx bake -f docker-bake.hcl -f ci.hcl --print 2>/dev/null | jq -c '.target[] | {args, labels, tags}'
{"args":{"MODE":"ci"},"labels":{"org.opencontainers.image.revision":"abc123"},"tags":["ci/app:abc123"]}
{"args":{"MODE":"ci"},"labels":{"org.opencontainers.image.revision":"abc123"},"tags":["ci/worker:dev"]}
```

A CI file can also add targets of its own, such as a `release` target that inherits `app` and adds `cache-to`, `platforms` and registry tags.

## The whole order

```diagram bake-layers
```

For each attribute of a target, the last of these that sets it wins:

1. the targets in `inherits`, in list order
2. the target's own block
3. the same target in files read later, such as `docker-bake.override.hcl` or a second `-f`
4. `--set`, and flags such as `--push` and `--load`

`--print` shows the result of all four, which is why it is the first thing to run when a build does not use the value you expect.

```command
id: set-arg
question: Build the target `api` with its build argument `MODE` set to `debug`, without changing any file.
accept:
  - docker buildx bake --set api.args.MODE=debug api
  - docker bake --set api.args.MODE=debug api
  - docker buildx bake api --set api.args.MODE=debug
  - docker bake api --set api.args.MODE=debug
pattern: '^docker (buildx )?bake (--set api\.args\.MODE=debug api|api --set api\.args\.MODE=debug)$'
```

```mistakes
- **Putting `tags` in a shared target.** Every target that inherits it and sets no tags of its own gets them.
- **Expecting a target's own `args` to replace the inherited map.** Maps merge key by key; only the keys you name change.
- **Using `null` to drop an inherited value.** It keeps the inherited one. Move the value out of the shared target instead.
- **Writing `--set app.platforms=…`.** The key is `platform`.
- **Naming a group in `--set`.** Name the targets, or use a pattern such as `*`.
- **Copying the whole Bake file for CI.** A small file passed with a second `-f` changes only what CI needs.
```

## Practice

```task
id: shared-base
title: One base, two images
goal: |
  The button below creates `~/lab/bake/inh` with the projects `app` and `api`. Each prints its `MSG` and `MODE` build arguments. Write `~/lab/bake/inh/docker-bake.hcl` with:

  - a target `_common` that sets the argument `MODE` to `prod` and the label `org.opencontainers.image.vendor` to `switchyard`, and no tags
  - `app` and `api`, which inherit `_common` and set only their context, their `MSG` (`app` and `api`) and their tag (`inh/app:1` and `inh/api:1`)
  - a `default` group with `app` and `api`

  Then build both with **one** `docker buildx bake` command that sets `MODE` to `debug` for `api` only.
hints:
  - "`inherits = [\"_common\"]` in both targets, and no `MODE` in either of them."
  - "`docker buildx bake --set api.args.MODE=debug`"
setup: |
  mkdir -p /home/learner/lab/bake/inh/app /home/learner/lab/bake/inh/api && cd /home/learner/lab/bake/inh
  rm -f docker-bake.hcl docker-bake.override.hcl docker-bake.json compose.yaml
  printf 'FROM alpine:3.22\nARG MSG=none\nARG MODE=none\nRUN echo "$MSG $MODE" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  cp app/Dockerfile api/Dockerfile
  docker rmi inh/app:1 inh/api:1 >/dev/null 2>&1; true
checks:
  - name: --list targets shows app and api, and hides _common
    run: cd /home/learner/lab/bake/inh && docker buildx bake --list type=targets,format=json 2>/dev/null | jq -r '[.[] | select(.group | not) | .name] | sort | join(" ")'
    expect: api app
  - name: Both targets get MODE and the vendor label from _common
    run: cd /home/learner/lab/bake/inh && docker buildx bake --set _common.args.MODE=probe --print 2>/dev/null | jq -r '[.target.app.args.MODE, .target.api.args.MODE, .target.app.labels["org.opencontainers.image.vendor"], .target.api.labels["org.opencontainers.image.vendor"]] | join(" ")'
    expect: probe probe switchyard switchyard
  - name: inh/app:1 was built with MODE=prod, inh/api:1 with MODE=debug
    run: docker run --rm inh/app:1 && docker run --rm inh/api:1
    expect: |-
      app prod
      api debug
solution: |
  cd /home/learner/lab/bake/inh
  cat > docker-bake.hcl <<'EOF'
  group "default" {
    targets = ["app", "api"]
  }

  target "_common" {
    args = {
      MODE = "prod"
    }
    labels = {
      "org.opencontainers.image.vendor" = "switchyard"
    }
  }

  target "app" {
    inherits = ["_common"]
    context  = "app"
    args = {
      MSG = "app"
    }
    tags = ["inh/app:1"]
  }

  target "api" {
    inherits = ["_common"]
    context  = "api"
    args = {
      MSG = "api"
    }
    tags = ["inh/api:1"]
  }
  EOF
  docker buildx bake --set api.args.MODE=debug
  cd ~
```

```exercise
id: ci-file
title: A file for CI
prompt: |
  The button below creates `~/lab/bake/ci`, whose `docker-bake.hcl` is the project's Bake file and stays as it is. Its `_common` target sets the argument `MODE` to `prod`. `app` and `worker` inherit `_common`, and are tagged `ci/app:dev` and `ci/worker:dev`. A `default` group builds both. `cat` it in the terminal to see it whole.

  Write `ci.hcl` next to it, so that `docker buildx bake -f docker-bake.hcl -f ci.hcl`:

  - builds **every** target that inherits `_common` with `MODE` set to `ci`, and the label `org.opencontainers.image.revision` set to the variable `SHA`
  - tags `app` as `ci/app:<SHA>` instead of `ci/app:dev`, and leaves `worker`'s tag alone

  `SHA` defaults to `unknown`. A plain `docker buildx bake`, without `ci.hcl`, must still build with `MODE=prod`.
file: /home/learner/lab/bake/ci/ci.hcl
lang: hcl
starter: |
  variable "SHA" {
    default = "unknown"
  }
lint:
  - name: ci.hcl changes the _common target
    match: 'target\s+"_common"'
setup: |
  mkdir -p /home/learner/lab/bake/ci/app /home/learner/lab/bake/ci/worker && cd /home/learner/lab/bake/ci
  printf 'FROM alpine:3.22\nARG MODE=none\nRUN echo "$MODE" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  cp app/Dockerfile worker/Dockerfile
  printf 'group "default" {\n  targets = ["app", "worker"]\n}\n\ntarget "_common" {\n  args = {\n    MODE = "prod"\n  }\n}\n\ntarget "app" {\n  inherits = ["_common"]\n  context  = "app"\n  tags     = ["ci/app:dev"]\n}\n\ntarget "worker" {\n  inherits = ["_common"]\n  context  = "worker"\n  tags     = ["ci/worker:dev"]\n}\n' > docker-bake.hcl
  docker rmi ci/app:abc123 ci/worker:dev >/dev/null 2>&1; true
before: |
  mkdir -p /home/learner/lab/bake/ci/app /home/learner/lab/bake/ci/worker && cd /home/learner/lab/bake/ci
  printf 'FROM alpine:3.22\nARG MODE=none\nRUN echo "$MODE" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  cp app/Dockerfile worker/Dockerfile
  printf 'group "default" {\n  targets = ["app", "worker"]\n}\n\ntarget "_common" {\n  args = {\n    MODE = "prod"\n  }\n}\n\ntarget "app" {\n  inherits = ["_common"]\n  context  = "app"\n  tags     = ["ci/app:dev"]\n}\n\ntarget "worker" {\n  inherits = ["_common"]\n  context  = "worker"\n  tags     = ["ci/worker:dev"]\n}\n' > docker-bake.hcl
  docker rmi ci/app:abc123 ci/worker:dev >/dev/null 2>&1; true
checks:
  - name: With SHA=abc123, app and worker get MODE=ci and the revision label
    run: cd /home/learner/lab/bake/ci && SHA=abc123 docker buildx bake -f docker-bake.hcl -f ci.hcl --print 2>/dev/null | jq -r '[.target.app.args.MODE, .target.worker.args.MODE, .target.app.labels["org.opencontainers.image.revision"], .target.worker.labels["org.opencontainers.image.revision"]] | join(" ")'
    expect: ci ci abc123 abc123
  - name: app is tagged ci/app:abc123, worker keeps ci/worker:dev, and SHA defaults to unknown
    run: cd /home/learner/lab/bake/ci && SHA=abc123 docker buildx bake -f docker-bake.hcl -f ci.hcl --print 2>/dev/null | jq -r '.target.app.tags[], .target.worker.tags[]' && docker buildx bake -f docker-bake.hcl -f ci.hcl --print app 2>/dev/null | jq -r '.target.app.tags[]'
    expect: |-
      ci/app:abc123
      ci/worker:dev
      ci/app:unknown
  - name: Without ci.hcl, both still build with MODE=prod
    run: cd /home/learner/lab/bake/ci && docker buildx bake --print 2>/dev/null | jq -r '[.target.app.args.MODE, .target.worker.args.MODE] | join(" ")'
    expect: prod prod
  - name: The CI build runs, and both images print ci
    run: cd /home/learner/lab/bake/ci && SHA=abc123 docker buildx bake -f docker-bake.hcl -f ci.hcl >/dev/null 2>&1 && docker run --rm ci/app:abc123 && docker run --rm ci/worker:dev
    expect: |-
      ci
      ci
solution: |
  variable "SHA" {
    default = "unknown"
  }

  target "_common" {
    args = {
      MODE = "ci"
    }
    labels = {
      "org.opencontainers.image.revision" = SHA
    }
  }

  target "app" {
    tags = ["ci/app:${SHA}"]
  }
```
