---
id: matrices
title: Matrix targets
summary: "Building the same image for several versions, modes or bases means near-identical targets. Learn how one target with a `matrix` becomes one target per combination, how to name them, how lists of objects carry several values at once, and how to build, list and override the targets a matrix makes."
minutes: 22
objectives:
  - Write a target with a `matrix` and a `name` template
  - Predict the targets a matrix of several keys makes, and the group it leaves behind
  - Use lists of objects to vary several attributes together
  - Build, print and override one variant or all of them
  - Drive a matrix from a variable, and know what an empty one does
sources:
  - title: Matrix targets
    url: https://docs.docker.com/build/bake/matrices/
  - title: Bake file reference
    url: https://docs.docker.com/build/bake/reference/
resources:
  - title: "Bake file reference: target.matrix"
    url: https://docs.docker.com/build/bake/reference/#targetmatrix
    kind: reference
    note: "The matrix and name attributes, and the rules for generated names."
  - title: "docker buildx bake"
    url: https://docs.docker.com/reference/cli/docker/buildx/bake/
    kind: reference
    note: "--print, --list and --set, which all work on generated targets."
---

## One target, several builds

An image built in two modes needs two targets that differ in one value. A `matrix` writes them for you:

```hcl
target "app" {
  name = "app-${mode}"
  matrix = {
    mode = ["dev", "prod"]
  }
  context = "app"
  args = {
    MODE = mode
  }
  tags = ["mx/app:${mode}"]
}
```

Each key of `matrix` is a list, and Bake makes one target for each value. Inside the block the key is a variable: `mode` is `"dev"` in one target and `"prod"` in the other. `name` names each one:

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c '.group.app, (.target | keys)'
{"targets":["app-dev","app-prod"]}
["app-dev","app-prod"]
```

The block's own name, `app`, becomes a **group** of the generated targets. `docker buildx bake app` builds both in parallel, and `docker buildx bake app-prod` builds one. Each generated target tags its own image:

```console runnable
$ docker buildx bake app --progress=plain 2>&1 | grep 'naming to'
#8 naming to docker.io/mx/app:prod done
#9 naming to docker.io/mx/app:dev done
$ docker run --rm mx/app:dev
dev on 3.22
$ docker run --rm mx/app:prod
prod on 3.22
```

`--list targets` is the quickest way to see what a matrix produced, without building anything. Add `description` to the block and it can use the matrix values too — here `description = "app built in ${mode} mode"`:

```console runnable
$ docker buildx bake --list targets
TARGET		DESCRIPTION
app		app-dev, app-prod
app-dev		app built in dev mode
app-prod	app built in prod mode
```

Three rows for one written target. The group's description is the list of what it will build, and each variant gets its own line with the description rendered for that value.

## Names

Every generated target needs a different name, made only of letters, digits, `_` and `-`. Both ways of getting that wrong are caught before anything is built.

Leave `name` out, and every variant is called `app`:

```console runnable
$ docker buildx bake -f bad1.hcl --print app
ERROR: bad1.hcl:1,8-13: Invalid name; duplicate name "app"
```

Put a value containing a dot into the name, as `"app-${alpine}"` does with `3.21`:

```console runnable
$ docker buildx bake -f bad2.hcl --print app
ERROR: bad2.hcl:1,8-13: Invalid name; only "[a-zA-Z0-9_-]+" are allowed
```

Both errors point at line 1 columns 8-13 — the `"app"` in `target "app"`, the block that generated the clash, rather than the line the matrix is on.

`replace` fixes the second. Only the target name is restricted, so the tag can keep the dot:

```hcl
target "app" {
  name = "app-${replace(alpine, ".", "-")}"
  matrix = {
    alpine = ["3.21", "3.22"]
  }
  context = "app"
  tags = ["mx/app:${alpine}"]
}
```

```console runnable
$ docker buildx bake -f ok2.hcl --print app 2>/dev/null | jq -c '.target | to_entries | map([.key, .value.tags[0]])'
[["app-3-21","mx/app:3.21"],["app-3-22","mx/app:3.22"]]
```

The name is sanitised and the tag is left as the version really is — which is what you want, since the name is only ever typed on the command line while the tag is what ships.

## Several keys

With more than one key Bake makes a target for **every combination**:

```hcl
target "app" {
  name = "app-${mode}-${replace(alpine, ".", "-")}"
  matrix = {
    mode   = ["dev", "prod"]
    alpine = ["3.21", "3.22"]
  }
  context = "app"
  args = {
    MODE   = mode
    ALPINE = alpine
  }
  tags = ["mx/app:${mode}-${alpine}"]
}
```

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c '.group.app.targets | sort'
["app-dev-3-21","app-dev-3-22","app-prod-3-21","app-prod-3-22"]
```

```diagram bake-matrix
```

Two lists of two make four targets; three lists of three would make 27. Keep a matrix to the combinations you ship.

```quiz
id: combinations
question: "A matrix has `mode = [\"dev\", \"prod\"]`, `alpine = [\"3.20\", \"3.21\", \"3.22\"]` and `arch = [\"amd64\", \"arm64\"]`. How many targets does it make?"
options:
  - "7, one per value"
  - "3, the length of the longest list"
  - text: "12, one per combination"
    correct: true
  - "It fails: a matrix takes one key"
explain: "Every combination of every key: 2 × 3 × 2 = 12. Measured on exactly that matrix, `.group.app.targets | length` is 12, from `app-dev-3-20-amd64` to `app-prod-3-22-arm64`."
```

## Values that go together

When values change together, such as a base version and the mode that goes with it, a product of two lists makes combinations you do not want. A list of **objects** gives exactly the variants you list:

```hcl
target "app" {
  name = "app-${item.name}"
  matrix = {
    item = [
      { name = "old", alpine = "3.21", mode = "legacy" },
      { name = "new", alpine = "3.22", mode = "current" },
    ]
  }
  context = "app"
  args = {
    ALPINE = item.alpine
    MODE   = item.mode
  }
  tags = ["mx/app:${item.name}"]
}
```

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c '.target[] | [.args.ALPINE, .args.MODE, .tags[0]]'
["3.22","current","mx/app:new"]
["3.21","legacy","mx/app:old"]
```

## Overriding what a matrix made

Generated targets are ordinary targets by the time `--set` is applied, so one of them can be overridden by its generated name:

```console runnable
$ docker buildx bake --print app --set app-prod.tags=mx/app:released 2>/dev/null | jq -c '.target | to_entries | map([.key, .value.tags])'
[["app-dev",["mx/app:dev"]],["app-prod",["mx/app:released"]]]
```

`app-dev` is untouched. A wildcard reaches all of them at once, which is how you change every variant without naming any:

```console runnable
$ docker buildx bake --print app --set 'app-*.args.MODE=audit' 2>/dev/null | jq -c '[.target[].args.MODE]'
["audit","audit"]
```

## A matrix from a variable

The list does not have to be written in the file. A variable with `type = list(string)` can be the matrix:

```hcl
variable "MODES" {
  type    = list(string)
  default = ["dev", "prod"]
}

target "app" {
  name = "app-${mode}"
  matrix = {
    mode = MODES
  }
  context = "app"
  tags = ["mx/app:${mode}"]
}
```

The default gives the two targets, and the environment can add a third without the file changing:

```console runnable
$ docker buildx bake -f var.hcl --print app 2>/dev/null | jq -c '.group.app.targets'
["app-dev","app-prod"]
$ MODES=dev,prod,audit docker buildx bake -f var.hcl --print app 2>/dev/null | jq -c '.group.app.targets'
["app-dev","app-prod","app-audit"]
```

The value is read as CSV, which is worth knowing because the two ways of making it empty fail differently. An empty list in the file — the same file with `default = []` — makes no targets, so there is nothing called `app` to build:

```console runnable
$ docker buildx bake -f empty.hcl app
ERROR: failed to find target app
$ docker buildx bake -f empty.hcl --list targets
TARGET	DESCRIPTION
```

An empty *environment variable* is not an empty list — it is a string that cannot be parsed as one:

```console runnable
$ MODES= docker buildx bake -f var.hcl app
ERROR: var.hcl:1,18-18: Invalid value; failed to convert variable MODES from CSV: failed to parse  as CSV: EOF
```

So a wrapper script that sets `MODES` from something that can come back empty fails with a parse error rather than building nothing, which is the better of the two but not the one most people expect.

Any attribute can depend on the matrix value, not only tags and arguments. `output = mode == "prod" ? ["type=docker"] : ["type=cacheonly"]` loads only the `prod` image and just builds the other:

```console runnable
$ docker buildx bake -f out.hcl --print app | jq -c '.target | map_values(.output)'
{"app-dev":[{"type":"cacheonly"}],"app-prod":[{"type":"docker"}]}
$ docker buildx bake -f out.hcl app 2>&1 | grep 'naming to'
#8 naming to docker.io/mx/app:prod done
$ docker image ls mx/app --format '{{.Repository}}:{{.Tag}}'
mx/app:prod
```

Both variants built; one image exists afterwards. That is the shape of a matrix where one variant is what you ship and the others only have to compile.

## Working with generated targets

| To | Use |
| --- | --- |
| build every variant | the block's name: `docker buildx bake app` |
| build one | its generated name: `docker buildx bake app-prod` |
| change one | `--set app-dev.tags=mx/x:1` |
| change all | a pattern: `--set 'app-*.args.EXTRA=1'` |
| share settings with the variants | `inherits` inside the matrix block, as in any target |
| build on one variant | another target with `inherits = ["app-dev"]` |

`app` itself is a group, not a target. Both ways of forgetting that fail, with two different messages:

```console runnable
$ docker buildx bake --print app --set app.tags=mx/app:x
ERROR: could not find any target matching 'app'
$ docker buildx bake -f inh.hcl --print onblock          # a target with inherits = ["app"]
ERROR: failed to find target app
```

`--set` is matching target names and finds none; `inherits` is resolving a target by name and finds none. Both reach for the written block, which no longer exists by the time either runs - the matrix replaced it with its variants and a group.

Inheriting **one variant** works, because that is a real target:

```console runnable
$ docker buildx bake -f inh2.hcl --print audit | jq -c .target.audit
{"context":"app","dockerfile":"Dockerfile","args":{"KEEP":"yes","MODE":"dev"},"tags":["mx/app:audit"]}
```

`MODE=dev` came from the variant, `KEEP=yes` from the block all variants share, and the tag is the inheriting target's own. And `inherits` **inside** the matrix block reaches every variant, which is the usual way to share settings:

```console runnable
$ docker buildx bake -f inh3.hcl --print app | jq -c '.target | map_values({args, labels})'
{"app-dev":{"args":{"MODE":"dev","SHARED":"everywhere"},"labels":{"org.opencontainers.image.vendor":"lab"}},
 "app-prod":{"args":{"MODE":"prod","SHARED":"everywhere"},"labels":{"org.opencontainers.image.vendor":"lab"}}}
```

### A matrix key is not a variable

It looks like one inside the block, and it is not one outside:

```console runnable
$ docker buildx bake --list variables
VARIABLE	TYPE	VALUE	DESCRIPTION
$ mode=override docker buildx bake --print app | jq -c '.group.app.targets'
["app-dev","app-prod"]
```

An empty variables table for a file whose only interesting name is `mode`, and setting `mode` in the environment changes nothing - matrix keys are local to the block. To make the list itself settable, put a `variable` in front of it, as the previous section does.

Two more mistakes the parser catches, and the second has help in it:

```console runnable
$ docker buildx bake -f dup.hcl --print app        # matrix = { mode = ["dev", "dev"] }
ERROR: dup.hcl:1,8-13: Invalid name; duplicate name "app-dev"
$ docker buildx bake -f miss.hcl --print app       # name = "app-${nope}"
ERROR: miss.hcl:2,20-24: Unknown variable; There is no variable named "nope". Did you mean "mode"?
```

A repeated value in a list collides exactly like a missing `name`, and a typo in a name gets a suggestion drawn from the matrix's own keys - worth reading the whole line before going looking.

```quiz
id: set-variant
question: "`app` is a matrix target that makes `app-dev` and `app-prod`. How do you add the build argument `DEBUG=1` to both for one run?"
options:
  - "`docker buildx bake --set app.args.DEBUG=1 app`"
  - text: "`docker buildx bake --set 'app-*.args.DEBUG=1' app`"
    correct: true
  - "`DEBUG=1 docker buildx bake app`"
  - "`docker buildx bake --set matrix.args.DEBUG=1 app`"
explain: "`app` is a group after the matrix is expanded, and `--set` matches targets. `app-*` matches every variant. An environment variable only sets Bake variables, not build arguments."
```

```command
id: one-variant
question: A matrix target `app` makes `app-dev` and `app-prod`. Build only the `prod` variant.
accept:
  - docker buildx bake app-prod
  - docker bake app-prod
pattern: '^docker (buildx )?bake app-prod$'
```

```mistakes
- **Leaving out `name`.** Every variant is then called the same, and Bake stops with `duplicate name`.
- **Putting a version with dots in `name`.** Use `replace(v, ".", "-")` in the name and keep the dots in the tag.
- **Crossing lists that belong together.** A list of objects gives the variants you want, not every combination.
- **Using the block's name in `--set` or `inherits`.** It is a group; use `app-*` or a generated name.
- **Letting a matrix grow.** Each key multiplies the build count.
```

## Practice

```task
id: alpine-versions
title: Two bases, one target
goal: |
  The button below creates `~/lab/bake/mx` with the project `app`, whose Dockerfile takes the build arguments `ALPINE` and `MODE` and prints both. Write `~/lab/bake/mx/docker-bake.hcl` with **one** target block, `app`, whose matrix builds it on Alpine **3.21 and 3.22**:

  - the targets are named `app-3-21` and `app-3-22`
  - the images are tagged `mx/app:3.21` and `mx/app:3.22`
  - `MODE` is `prod` in both

  Then build both with `docker buildx bake app`.
hints:
  - "`matrix = { alpine = [\"3.21\", \"3.22\"] }`, and `args = { ALPINE = alpine, MODE = \"prod\" }`."
  - "`name = \"app-${replace(alpine, \".\", \"-\")}\"` and `tags = [\"mx/app:${alpine}\"]`."
setup: |
  mkdir -p /home/learner/lab/bake/mx/app && cd /home/learner/lab/bake/mx
  rm -f docker-bake.hcl docker-bake.override.hcl docker-bake.json compose.yaml
  printf 'ARG ALPINE=3.22\nFROM alpine:${ALPINE}\nARG MODE=none\nRUN echo "$MODE on $(cut -d. -f1,2 /etc/alpine-release)" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  docker rmi mx/app:3.21 mx/app:3.22 >/dev/null 2>&1; true
checks:
  - name: The file has one target block
    run: grep -c '^target' /home/learner/lab/bake/mx/docker-bake.hcl
    expect: "1"
  - name: app is a group of app-3-21 and app-3-22
    run: cd /home/learner/lab/bake/mx && docker buildx bake --print app 2>/dev/null | jq -r '.group.app.targets | sort | join(" ")'
    expect: app-3-21 app-3-22
  - name: mx/app:3.21 and mx/app:3.22 run prod on their Alpine version
    run: docker run --rm mx/app:3.21 && docker run --rm mx/app:3.22
    expect: |-
      prod on 3.21
      prod on 3.22
solution: |
  cd /home/learner/lab/bake/mx
  cat > docker-bake.hcl <<'EOF'
  target "app" {
    name = "app-${replace(alpine, ".", "-")}"
    matrix = {
      alpine = ["3.21", "3.22"]
    }
    context = "app"
    args = {
      ALPINE = alpine
      MODE   = "prod"
    }
    tags = ["mx/app:${alpine}"]
  }
  EOF
  docker buildx bake app
  cd ~
```

```exercise
id: paired-variants
title: Variants that go together
prompt: |
  This target builds one variant. Turn it into a matrix of **objects** that builds exactly these two, and no mixes of them:

  - `edge`: `ALPINE` 3.22, `MODE` current, tagged `mxo/app:edge`
  - `lts`: `ALPINE` 3.21, `MODE` legacy, tagged `mxo/app:lts`

  The generated targets are named `app-edge` and `app-lts`, and `docker buildx bake app` builds both. The checker prints the targets, builds them and runs both images.
file: /home/learner/lab/bake/mxo/docker-bake.hcl
lang: hcl
starter: |
  target "app" {
    context = "app"
    args = {
      ALPINE = "3.22"
      MODE   = "current"
    }
    tags = ["mxo/app:edge"]
  }
lint:
  - name: The target has a matrix
    match: 'matrix\s*='
before: |
  mkdir -p /home/learner/lab/bake/mxo/app
  printf 'ARG ALPINE=3.22\nFROM alpine:${ALPINE}\nARG MODE=none\nRUN echo "$MODE on $(cut -d. -f1,2 /etc/alpine-release)" > /msg\nCMD ["cat","/msg"]\n' > /home/learner/lab/bake/mxo/app/Dockerfile
  docker rmi mxo/app:edge mxo/app:lts >/dev/null 2>&1; true
checks:
  - name: app is a group of app-edge and app-lts, and nothing else
    run: cd /home/learner/lab/bake/mxo && docker buildx bake --print app 2>/dev/null | jq -r '.group.app.targets | sort | join(" ")'
    expect: app-edge app-lts
  - name: Each variant has its own ALPINE, MODE and tag
    run: cd /home/learner/lab/bake/mxo && docker buildx bake --print app 2>/dev/null | jq -r '.target["app-edge"], .target["app-lts"] | [.args.ALPINE, .args.MODE, (.tags | join(","))] | join(" ")'
    expect: |-
      3.22 current mxo/app:edge
      3.21 legacy mxo/app:lts
  - name: Both images build and run
    run: cd /home/learner/lab/bake/mxo && docker buildx bake app >/dev/null 2>&1 && docker run --rm mxo/app:edge && docker run --rm mxo/app:lts
    expect: |-
      current on 3.22
      legacy on 3.21
solution: |
  target "app" {
    name = "app-${v.name}"
    matrix = {
      v = [
        { name = "edge", alpine = "3.22", mode = "current" },
        { name = "lts", alpine = "3.21", mode = "legacy" },
      ]
    }
    context = "app"
    args = {
      ALPINE = v.alpine
      MODE   = v.mode
    }
    tags = ["mxo/app:${v.name}"]
  }
```
