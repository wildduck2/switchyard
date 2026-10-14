---
id: variables-and-functions
title: Variables and functions
summary: "A Bake file with fixed tags builds one version. Learn how `variable` blocks take their value from a default, a later file, the environment or `--var`, how types and `validation` blocks catch bad values before a build starts, and how built-in and your own functions turn one version number into every tag you push."
minutes: 24
objectives:
  - Declare variables with defaults, and use them in tags, arguments and labels
  - Set a variable from `--var`, the environment or an override file, and know which one wins
  - Give variables a type and `validation` blocks, and read their errors
  - Compute values with expressions and built-in functions
  - Write your own functions with `function` blocks
sources:
  - title: Variables in Bake
    url: https://docs.docker.com/build/bake/variables/
  - title: Functions
    url: https://docs.docker.com/build/bake/funcs/
  - title: Expression evaluation in Bake
    url: https://docs.docker.com/build/bake/expressions/
  - title: Bake file reference
    url: https://docs.docker.com/build/bake/reference/
resources:
  - title: "Bake standard library functions"
    url: https://docs.docker.com/build/bake/stdlib/
    kind: reference
    note: "Every built-in function Bake knows, with its arguments."
  - title: "docker buildx bake"
    url: https://docs.docker.com/reference/cli/docker/buildx/bake/
    kind: reference
    note: "The command's flags, among them --var and --list variables."
  - title: "HCL native syntax specification"
    url: https://github.com/hashicorp/hcl/blob/main/hclsyntax/spec.md
    kind: spec
    note: "Templates, conditionals and for expressions, as the language defines them."
---

## Variables

A `variable` block names a value with a default, and `${…}` puts it into a string:

```hcl
variable "TAG" {
  default     = "dev"
  description = "Image tag"
}

target "app" {
  context = "app"
  tags    = ["app:${TAG}"]
  args = {
    MSG = "tag ${TAG}"
  }
}
```

The default is used until something sets the variable. The quickest way is an environment variable **of the same name**:

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:dev"]
$ TAG=1.2.0 docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:1.2.0"]
$ docker buildx bake --var TAG=2.0 --print app 2>/dev/null | jq -c .target.app.tags
["app:2.0"]
```

`--list variables` shows every variable, with its type, current value and description:

```console runnable
$ docker buildx bake --list variables 2>/dev/null
VARIABLE  TYPE  VALUE  DESCRIPTION
TAG             dev    Image tag
```

With a `type`, the TYPE column fills in:

```console runnable
$ docker buildx bake --list variables
VARIABLE     TYPE            VALUE             DESCRIPTION
PLATFORMS    list of string  ["linux/amd64"]   Platforms to build
PUSH_LATEST  bool            false             Also tag latest
RETRIES      number          3                 How many times to retry
TAG                          dev               Image tag
```

Sorted by name, with the value as it stands for this invocation rather than the default — so running it with `TAG=1.2.0` in the environment shows `1.2.0`. `TAG` has an empty TYPE because its block has no `type`; the type is inferred from the default and not reported.

## Which value wins

A variable takes the first of these that sets it:

| Source | Example |
| --- | --- |
| a `--var` flag | `docker buildx bake --var TAG=flag` |
| an environment variable | `TAG=env docker buildx bake` |
| a file read later | `TAG = "mine"` in `docker-bake.override.hcl` |
| the `default` | in the `variable` block |

The override file can set a variable with a bare `TAG = "mine"` line, or with a second `variable "TAG"` block. Either way the environment still beats it, and `--var` beats both:

```diagram bake-variables
```

```console runnable
$ cat docker-bake.override.hcl
TAG = "mine"
$ docker buildx bake --print app | jq -c .target.app.tags
["app:mine"]
$ TAG=env docker buildx bake --print app | jq -c .target.app.tags
["app:env"]
$ TAG=env docker buildx bake --var TAG=flag --print app | jq -c .target.app.tags
["app:flag"]
```

The file beats the default, the environment beats the file, the flag beats the environment. Three things about the environment catch people out, and each is one line:

```console runnable
$ tag=9 docker buildx bake --print app | jq -c .target.app.tags
["app:dev"]
$ TAG= docker buildx bake --print app | jq -c .target.app.tags
["app:"]
$ docker buildx bake --var NOPE=x --print app | jq -c .target.app.tags
["app:dev"]
```

- **Names match exactly.** `tag=9` left the default alone.
- **Empty counts as set.** `TAG=` produced `app:` — a tag with no tag — rather than falling back to `dev`. In CI, `TAG=$(git describe)` on a repository with no tags does exactly this.
- **`--var` with a name no variable has is ignored**, with no warning and exit 0, so a typo in a flag builds with the default and nothing tells you.

And the one that is hardest to debug, because the file looks right: **every name is looked up in the environment**, including names the shell already uses.

```console runnable
$ cat home.hcl
variable "HOME" {
  default = "unset"
}

target "app" {
  context = "app"
  args    = { WHERE = HOME }
}
$ docker buildx bake -f home.hcl --print app | jq -c .target.app.args
{"WHERE":"/home/learner"}
$ echo "$HOME"
/home/learner
```

The default `unset` never appears. Give variables names no shell uses — a prefix is enough.

```quiz
id: which-wins
question: "`TAG` defaults to `dev`, and `docker-bake.override.hcl` has `TAG = \"mine\"`. What tag does `TAG=ci docker buildx bake --var TAG=local app` use?"
options:
  - "`dev`, the default"
  - "`mine`, because the override file is read last"
  - "`ci`, because the environment beats files and flags"
  - text: "`local`"
    correct: true
explain: "`--var` beats the environment, which beats any file, which beats the default."
```

## Types

A variable without a `type` takes its type from its default. With `type`, Bake converts the value from the environment and rejects what does not fit:

```hcl
variable "PUSH_LATEST" {
  type    = bool
  default = false
}

variable "PLATFORMS" {
  type    = list(string)
  default = ["linux/amd64"]
}

target "app" {
  context   = "app"
  platforms = PLATFORMS
  tags      = PUSH_LATEST ? ["app:latest"] : ["app:dev"]
}
```

```console runnable
$ PUSH_LATEST=1 docker buildx bake --print app | jq -c .target.app.tags
["app:latest"]
$ PUSH_LATEST=yes docker buildx bake --print app
ERROR: docker-bake.hcl:6,24-24: Invalid value; failed to parse PUSH_LATEST as bool: strconv.ParseBool: parsing "yes": invalid syntax
$ RETRIES=many docker buildx bake --print app
ERROR: docker-bake.hcl:12,20-20: Invalid value; failed to parse RETRIES as number: strconv.ParseFloat: parsing "many": invalid syntax
$ PLATFORMS=linux/amd64,linux/arm64 docker buildx bake --print app | jq -c .target.app.platforms
["linux/amd64","linux/arm64"]
$ PLATFORMS='["linux/amd64"]' docker buildx bake --print app
ERROR: docker-bake.hcl:18,22-22: Invalid value; failed to convert variable PLATFORMS from CSV: failed to parse ["linux/amd64"] as CSV: parse error on line 1, column 2: bare " in non-quoted-field
```

`1` is accepted as `true` and `yes` is not, because Bake hands the string to Go's `strconv.ParseBool`, whose vocabulary is `1 t T TRUE true True 0 f F FALSE false False` and nothing else. The error names the function, which is the quickest way to know what a type will accept: `ParseBool` and `ParseFloat` are documented in Go, not in Bake. And a list is **CSV**, in so many words — `["a"]` fails in the CSV parser at column 2, on the quote.

| `type` | From the environment |
| --- | --- |
| `string` | as written |
| `bool` | `true`, `false`, `1`, `0`; anything else is an error |
| `number` | a number, or `failed to parse … as number` |
| `list(string)` | comma-separated: `a,b`, not JSON |

A list default **needs** `type = list(string)` before the environment can set it:

```console runnable
$ PLATFORMS=linux/amd64,linux/arm64 docker buildx bake -f notype.hcl --print app
ERROR: notype.hcl:1,22-22: Invalid value; unsupported type tuple for variable PLATFORMS
$ docker buildx bake -f notype.hcl --print app | jq -c .target.app.platforms
["linux/amd64"]
```

The same file is fine until the environment touches it, which is the worst version of this bug: it works on your machine and stops in CI, where `PLATFORMS` is set.

```quiz
id: list-type
question: "`variable \"PLATFORMS\" { default = [\"linux/amd64\"] }` has no `type`. What does `PLATFORMS=linux/amd64,linux/arm64 docker buildx bake` do?"
options:
  - Builds for both platforms
  - Builds for `linux/amd64` only, ignoring the environment
  - text: "Fails with `unsupported type tuple for variable PLATFORMS`, until the block gets `type = list(string)`"
    correct: true
  - Builds one platform named `linux/amd64,linux/arm64`
explain: A list without a type cannot be converted from a string. Add `type = list(string)` and the comma-separated value works.
```

## Validation

A `validation` block checks the value before anything builds. Its `condition` must be true, and `error_message` is what the user sees:

```hcl
variable "TAG" {
  default = "dev"
  validation {
    condition     = TAG == "dev" || can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", TAG))
    error_message = "TAG must be dev or a version like 1.2.3."
  }
}
```

```console runnable
$ TAG=latest docker buildx bake --print app
ERROR: docker-bake.hcl:4,21-82: Validation failed; TAG must be dev or a version like 1.2.3.
$ TAG=1.2.3 docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:1.2.3"]
```

`can(…)` is true when the expression inside has no error, so `can(regex(…))` asks "does it match".

A variable can have several `validation` blocks. Bake reports the **first** that fails and counts the others rather than listing them — three blocks checking that a tag is non-empty, lowercase and free of spaces:

```console runnable
$ TAG="Big Tag" docker buildx bake -f val.hcl --print app
ERROR: val.hcl:8,21-38: Validation failed; TAG must be lowercase., and 1 other diagnostic(s)
$ TAG="Big" docker buildx bake -f val.hcl --print app
ERROR: val.hcl:8,21-38: Validation failed; TAG must be lowercase.
$ TAG= docker buildx bake -f val.hcl --print app
ERROR: val.hcl:4,21-30: Validation failed; TAG must not be empty.
$ TAG=ok docker buildx bake -f val.hcl --print app | jq -c .target.app.tags
["app:ok"]
```

`Big Tag` breaks two rules and the message mentions one, with `and 1 other diagnostic(s)` standing in for the rest. So after fixing what a validation error names, expect the next one — and write each `error_message` so that it is useful on its own, since it may be the only one shown.

A condition can only use functions Bake has. `strcontains`, which Terraform's HCL provides, is not among them: `Call to unknown function; There is no function named "strcontains".` `replace(TAG, " ", "")` compared against `TAG` does the same job with what is available.

## Expressions

Anywhere a value goes, an expression can go:

| Expression | Example |
| --- | --- |
| template | `"app:${TAG}"` |
| condition | `PUSH_LATEST ? ["app:latest"] : []` |
| `for` | `[for p in ["1", "1.4"] : "app:${p}"]` |
| another target's attribute | `target.base.context` |
| arithmetic and comparison | `N * 2`, `TAG == "dev"`, `&&`, `\|\|` |

A variable's default can use another variable, and follows it when it changes:

```hcl
variable "VERSION" {
  default = "1.4.2"
}

variable "MAJOR" {
  default = split(".", VERSION)[0]
}

target "app" {
  context = "app"
  tags    = ["app:${VERSION}", "app:${MAJOR}"]
}
```

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:1.4.2","app:1"]
$ VERSION=2.0.1 docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:2.0.1","app:2"]
```

An argument whose value is `null` is left out, so `EXTRA = null` passes no `EXTRA` at all and the Dockerfile's own default applies:

```console runnable
$ docker buildx bake -f nul.hcl --print app | jq -c .target.app.args
{"MSG":"set"}
```

`EXTRA` is not in the result — not an empty string, not `null`, absent. A name that is not a variable stops Bake instead:

```console runnable
$ docker buildx bake -f nope.hcl --print app
ERROR: nope.hcl:3,21-25: Unknown variable; There is no variable named "NOPE"., and 1 other diagnostic(s)
```

## Built-in functions

Bake has dozens of built-in functions. These cover most tag and label work:

| Function | Example | Gives |
| --- | --- | --- |
| `split`, `join` | `join(".", ["1", "4"])` | `"1.4"` |
| `trimprefix`, `replace` | `trimprefix("v1.4.2", "v")` | `"1.4.2"` |
| `upper`, `lower` | `lower("ABC")` | `"abc"` |
| `regex` | `regex("^v?(\\d+)\\.(\\d+)", "v1.4.2")` | `["1", "4"]`, or an error |
| `concat`, `slice`, `length` | `concat(["a"], ["b"])` | `["a", "b"]` |
| `equal`, `notequal` | `notequal("", REGISTRY)` | `true` when a registry is set |
| `timestamp`, `formatdate` | `formatdate("YYYY-MM-DD", timestamp())` | `"2026-09-28"` |
| `sha256`, `substr` | `substr(sha256("x"), 0, 8)` | `"2d711642"` |

Every row of that table, as one target's build arguments, so none of it has to be taken on trust:

```console runnable
$ docker buildx bake -f fn.hcl --print app | jq -r '.target.app.args | to_entries[] | "\(.key) = \(.value)"'
CONCAT = a,b
DATE = 2026-10-08
EQUAL = true
JOIN = 1.4
LENGTH = 3
LOWER = abc
NOTEQUAL = false
REGEX = 1,4
REPLACE = a_b_c
SHA = 2d711642
SLICE = a,b
TRIMPREFIX = 1.4.2
UPPER = ABC
```

Two notes on reading that. `NOTEQUAL` is `false` because `REGISTRY` defaults to `""`, which is the idiom's whole point — `notequal("", REGISTRY)` is a "has a registry been set" test, and it flips when one is:

```console runnable
$ REGISTRY=localhost:5000 docker buildx bake -f fn.hcl --print app | jq -r .target.app.args.NOTEQUAL
true
```

And `DATE` comes from `timestamp()`, which is evaluated when Bake runs, so it is the build's date and it changes every day. A tag built from it is never cache-stable; that is usually what a date label is for and never what a cache key wants.

## Your own functions

A `function` block has `params` and a `result`, and is called like a built-in one:

```hcl
variable "VERSION" {
  default = "v1.4.2"
}

function "semver" {
  params = [v]
  result = regex("^v?([0-9]+)\\.([0-9]+)\\.([0-9]+)$", v)
}

function "tags" {
  params = [name, v]
  result = [for p in [semver(v)[0], join(".", slice(semver(v), 0, 2)), join(".", semver(v))] : "${name}:${p}"]
}

target "app" {
  context = "app"
  tags    = tags("app", VERSION)
}
```

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:1","app:1.4","app:1.4.2"]
$ VERSION=2.10.0 docker buildx bake --print app 2>/dev/null | jq -c .target.app.tags
["app:2","app:2.10","app:2.10.0"]
$ VERSION=main docker buildx bake --print app
ERROR: docker-bake.hcl:17,13-18: Error in function call; Call to function "tags" failed: docker-bake.hcl:12,23-30: Error in function call; Call to function "semver" failed: docker-bake.hcl:7,12-18: Error in function call; Call to function "regex" failed: pattern did not match any part of the given string.., and 2 other diagnostic(s)., and 1 other diagnostic(s)
```

- Read that error **from the outside in**, because it is the call chain: line 17 called `tags`, which at line 12 called `semver`, which at line 7 called `regex`, and `regex` is the one that failed. With nested functions this is how you find the function actually at fault rather than the one you called.
- **`pattern did not match any part of the given string`** is `regex`'s failure, not a validation message. `regex` has no way to return "no match": it errors. That is why `semver` is only safe on input that has already been checked, and why the `validation` block of the previous section is worth having -- a bad `VERSION` should be refused by name, not surfaced as this.
- **`and 2 other diagnostic(s)`** is Bake saying it stopped reporting: `tags` calls `semver` three times, so the same failure happened three times, and only the first is spelled out.


`variadic_params = rest` collects any further arguments into a list, so one function takes as many tags as it is given:

```hcl
function "tagall" {
  params          = [name]
  variadic_params = rest
  result          = [for t in rest : "${name}:${t}"]
}
```

```console runnable
$ docker buildx bake -f var.hcl --print one many none | jq -c '[.target | to_entries[] | {(.key): .value.tags}]'
[{"many":["app:1","app:1.4","app:1.4.2","app:latest"]},{"none":null},{"one":["app:1"]}]
```

One, four, or none: `tagall("app")` with nothing variadic gives `null` rather than `[]`, and a target with `tags: null` builds an untagged image rather than failing. Worth a `length(rest) > 0` check if the call is generated.

A function can use variables and other functions. It cannot read a target:

```console runnable
$ docker buildx bake -f ft.hcl --print app
ERROR: ft.hcl:3,12-30: Invalid expression; variable "target" does not exist: undefined
```

Functions are evaluated before targets exist — `target` is not a thing yet, which is why the message calls it an undefined variable rather than an unknown target. A function takes what it needs as a parameter.

Bake also sets two variables of its own:

- `BAKE_CMD_CONTEXT` is where the build context comes from: `cwd://` for the working directory, or the Git URL of a remote Bake definition.
- `BAKE_LOCAL_PLATFORM` is the platform of the machine running Bake.

Passing both through as build arguments shows what they hold:

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c '.target.app.args'
{"CTX":"cwd://","PLAT":"linux/arm64/v8"}
```

- **`cwd://`** has that trailing `//` because it is a URL scheme with an empty host: the same slot that holds `https://github.com/...` for a remote definition. A Bake file can branch on it to tell a local build from a remote one.
- **`linux/arm64/v8`** carries the variant, `v8`, which `--platform linux/arm64` leaves off. It is the running machine, not the build's target, so it is for choosing a default rather than for naming what to produce.

```command
id: set-version
question: Build the Bake files in the current directory with the variable `VERSION` set to `2.0.0` by a flag, without changing any file.
accept:
  - docker buildx bake --var VERSION=2.0.0
  - docker bake --var VERSION=2.0.0
pattern: '^docker (buildx )?bake --var VERSION=2\.0\.0$'
```

```mistakes
- **Naming a variable after a shell variable.** `HOME`, `USER` or `PATH` take the shell's value, not your default.
- **Exporting an empty variable in CI.** `TAG=` is set, and gives `app:`.
- **Passing a list from the environment as JSON.** Bake reads `a,b`, and only when the variable has `type = list(string)`.
- **Misspelling a `--var` name.** Bake ignores it without a warning. Check with `--list variables` or `--print`.
- **Letting a bad version reach the registry.** A `validation` block stops it before the build starts.
```

## Practice

```task
id: versioned
title: One version, every tag
goal: |
  The button below creates `~/lab/bake/vars` with the project `app`. Write `~/lab/bake/vars/docker-bake.hcl` with a variable `VERSION`, default `1.0.0`, and a target `app` that:

  - tags `vars/app:<VERSION>` and `vars/app:<major>`, where major is the part before the first dot: `vars/app:1.0.0` and `vars/app:1` by default
  - sets the build argument `MSG` to `version <VERSION>`
  - sets the label `org.opencontainers.image.version` to `VERSION`

  Then build version **3.1.0** with `--var`, without editing the file.
hints:
  - "`split(\".\", VERSION)[0]` is the major version."
  - "`tags = [\"vars/app:${VERSION}\", \"vars/app:${split(\".\", VERSION)[0]}\"]`"
  - "`docker buildx bake --var VERSION=3.1.0 app`"
setup: |
  mkdir -p /home/learner/lab/bake/vars/app && cd /home/learner/lab/bake/vars
  rm -f docker-bake.hcl docker-bake.override.hcl docker-bake.json compose.yaml
  printf 'FROM alpine:3.22\nARG MSG=app\nRUN echo "$MSG" > /msg\nCMD ["cat","/msg"]\n' > app/Dockerfile
  docker rmi vars/app:3 vars/app:3.1.0 >/dev/null 2>&1; true
checks:
  - name: By default app is tagged vars/app:1 and vars/app:1.0.0
    run: cd /home/learner/lab/bake/vars && docker buildx bake --print app 2>/dev/null | jq -r '.target.app.tags | sort | join(" ")'
    expect: vars/app:1 vars/app:1.0.0
  - name: VERSION=2.3.4 in the environment gives vars/app:2 and vars/app:2.3.4, with MSG and the label
    run: cd /home/learner/lab/bake/vars && VERSION=2.3.4 docker buildx bake --print app 2>/dev/null | jq -r '(.target.app.tags | sort | join(" ")), .target.app.args.MSG, .target.app.labels["org.opencontainers.image.version"]'
    expect: |-
      vars/app:2 vars/app:2.3.4
      version 2.3.4
      2.3.4
  - name: vars/app:3 was built from version 3.1.0
    run: docker run --rm vars/app:3 && docker image inspect vars/app:3.1.0 --format '{{index .Config.Labels "org.opencontainers.image.version"}}'
    expect: |-
      version 3.1.0
      3.1.0
solution: |
  cd /home/learner/lab/bake/vars
  cat > docker-bake.hcl <<'EOF'
  variable "VERSION" {
    default = "1.0.0"
  }

  target "app" {
    context = "app"
    tags    = ["vars/app:${VERSION}", "vars/app:${split(".", VERSION)[0]}"]
    args = {
      MSG = "version ${VERSION}"
    }
    labels = {
      "org.opencontainers.image.version" = VERSION
    }
  }
  EOF
  docker buildx bake --var VERSION=3.1.0 app
  cd ~
```

```exercise
id: release-guard
title: Only real versions
prompt: |
  Two changes to this Bake file:

  1. `VERSION` must be three numbers joined by dots, like `1.2.3`. Anything else, such as `main`, `1.2` or `v1.2.3`, must stop Bake with an error message you write. A `validation` block with `can(regex(…))` does it; write the dot in the pattern as `\\.`.
  2. When `LATEST` is `true`, `app` is also tagged `guard/app:latest`. `concat` and a condition do it.

  The checker runs `--print` with several values of `VERSION` and `LATEST`, and builds `app` once.
file: /home/learner/lab/bake/guard/docker-bake.hcl
lang: hcl
starter: |
  variable "VERSION" {
    default = "0.1.0"
  }

  variable "LATEST" {
    type    = bool
    default = false
  }

  target "app" {
    context = "app"
    tags    = ["guard/app:${VERSION}"]
  }
lint:
  - name: VERSION has a validation block
    match: 'validation\s*\{'
before: |
  mkdir -p /home/learner/lab/bake/guard/app
  printf 'FROM alpine:3.22\nCMD ["echo","guard"]\n' > /home/learner/lab/bake/guard/app/Dockerfile
  docker rmi guard/app:4.5.6 guard/app:latest >/dev/null 2>&1; true
checks:
  - name: main, 1.2 and v1.2.3 fail the validation
    run: cd /home/learner/lab/bake/guard && for v in main 1.2 v1.2.3; do VERSION=$v docker buildx bake --print app 2>&1 | grep -q 'Validation failed' && echo rejected || echo accepted; done | paste -sd' '
    expect: rejected rejected rejected
  - name: VERSION=1.2.3 is tagged guard/app:1.2.3 only
    run: cd /home/learner/lab/bake/guard && VERSION=1.2.3 docker buildx bake --print app 2>/dev/null | jq -r '.target.app.tags | sort | join(" ")'
    expect: guard/app:1.2.3
  - name: With LATEST=true it is also tagged guard/app:latest
    run: cd /home/learner/lab/bake/guard && VERSION=1.2.3 LATEST=true docker buildx bake --print app 2>/dev/null | jq -r '.target.app.tags | sort | join(" ")'
    expect: guard/app:1.2.3 guard/app:latest
  - name: The build gives guard/app:4.5.6 and guard/app:latest as one image
    run: 'cd /home/learner/lab/bake/guard && VERSION=4.5.6 LATEST=true docker buildx bake app >/dev/null 2>&1 && ids=$(docker image inspect guard/app:4.5.6 guard/app:latest --format ''{{.Id}}'' 2>/dev/null); printf "%s %s\n" "$(printf ''%s\n'' "$ids" | grep -c .)" "$(printf ''%s\n'' "$ids" | sort -u | grep -c .)"'
    expect: "2 1"
solution: |
  variable "VERSION" {
    default = "0.1.0"
    validation {
      condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", VERSION))
      error_message = "VERSION must look like 1.2.3."
    }
  }

  variable "LATEST" {
    type    = bool
    default = false
  }

  target "app" {
    context = "app"
    tags    = concat(["guard/app:${VERSION}"], LATEST ? ["guard/app:latest"] : [])
  }
```
