---
id: target-contexts
title: Chaining targets
summary: "One target's result can be another target's base image or build input, without pushing or loading anything in between. Learn how `target:` contexts chain builds, what Bake builds and exports along the way, how to add test and smoke targets that export nothing, and why a failing test does not stop the other targets of a group."
minutes: 18
objectives:
  - Use one target's result in another with `contexts = { name = "target:…" }`
  - Know that a target used this way builds once and exports nothing of its own
  - Write test and smoke targets with `output = ["type=cacheonly"]` and `dockerfile-inline`
  - Know what happens to the other targets when one of them fails
sources:
  - title: Using Bake with additional contexts
    url: https://docs.docker.com/build/bake/contexts/
  - title: Bake file reference
    url: https://docs.docker.com/build/bake/reference/
resources:
  - title: "Bake file reference: target.contexts"
    url: https://docs.docker.com/build/bake/reference/#targetcontexts
    kind: reference
    note: "Every kind of source a context can be, target: among them."
  - title: "Cache-only output"
    url: https://docs.docker.com/build/exporters/#cache-only-output
    kind: reference
    note: "The output that builds and caches but exports nothing."
---

## One target as another's base

The named contexts lesson in the last module replaced a `FROM` with `--build-context`. In Bake, a context can also be **another target**:

```hcl
group "default" {
  targets = ["app", "api"]
}

target "base" {
  context = "base"
  args = {
    TEAM = "web"
  }
}

target "app" {
  context = "app"
  contexts = {
    base = "target:base"
  }
  tags = ["chain/app:1"]
}

target "api" {
  context = "api"
  contexts = {
    base = "target:base"
  }
  tags = ["chain/api:1"]
}
```

`app/Dockerfile` and `api/Dockerfile` both start with `FROM base`. Without the context BuildKit looks for an image called `base` on Docker Hub:

```console runnable
$ docker buildx build -t chain/x app
ERROR: failed to build: failed to solve: base: failed to resolve source metadata for docker.io/library/base:latest: docker.io/library/base:latest: not found
```

With it, `FROM base` is the result of the target `base`, built in the same run:

```console runnable
$ docker buildx bake --progress=plain 2>&1 | grep -E '^#[0-9]+ \[(base|app|api) ' | grep RUN
#10 [base 2/2] RUN apk add --no-cache jq >/dev/null && echo "base for web" > /base.txt
#10 [api 2/2] RUN apk add --no-cache jq >/dev/null && echo "base for web" > /base.txt
$ docker run --rm chain/app:1
base for web
/usr/bin/jq
$ docker run --rm chain/api:1
api
base for web
$ docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E 'chain|base'
chain/app:1
chain/api:1
```

Three things show in that output:

- **`base` is built once.** Both lines are step `#10` — one step, printed once for each target waiting on it. Which target names appear there varies between runs, since it depends on which one asked first; the number is the part that means something.
- **`base` is not exported.** That last command greps for `base` as well as `chain`, and only the two tagged images come back. `base` exists as a step of `app` and `api` and nowhere else.
- **Changing `base` changes both**, which `--set` can do from the command line without touching the file:

```console runnable
$ docker buildx bake --set base.args.TEAM=data
$ docker run --rm chain/app:1
base for data
/usr/bin/jq
$ docker run --rm chain/api:1
api
base for data
```

```diagram bake-chain
```

The same works for any use of a named context, such as `COPY --from=deps /out /out` with `contexts = { deps = "target:deps" }`. `--print` is the quickest way to confirm a chain is wired the way you meant, since it resolves the whole file without building anything:

```console runnable
$ docker buildx bake --print app 2>/dev/null | jq -c '.target.app | {context, contexts}'
{"context":"app","contexts":{"base":"target:base"}}
```

The two ways to get a chain wrong are both caught there, before a build starts. A target that is not in the file:

```console runnable
$ docker buildx bake -f nope.hcl app
ERROR: failed to find target nope
```

And two targets that take each other as a base:

```console runnable
$ docker buildx bake -f loop.hcl a
ERROR: infinite loop from b to a
```

The second message names the edge it came back along, `from b to a`, which is the quickest way to find the pair in a file with many targets.

```quiz
id: what-exported
question: "`app` has `contexts = { base = \"target:base\" }` and the tag `chain/app:1`. `base` has no tags. After `docker buildx bake app` on the docker driver, which images are there?"
options:
  - "`chain/app:1` and an untagged image for `base`"
  - text: "Only `chain/app:1`: `base` is built as a step of `app` and not exported"
    correct: true
  - "None: a target with a `target:` context needs `--load`"
  - "It fails, because `base` has no tag to reference"
explain: A target used as a context is part of the other build. Only the targets you ask for are exported.
```

## Targets that export nothing

A target does not need to produce an image. Tests usually are a Dockerfile stage, and a target with `output = ["type=cacheonly"]` builds it, keeps the cache and exports nothing:

```hcl
group "default" {
  targets = ["test", "app"]
}

target "_src" {
  context = "app"
}

target "test" {
  inherits = ["_src"]
  target   = "test"
  output   = ["type=cacheonly"]
}

target "app" {
  inherits = ["_src"]
  target   = "release"
  tags     = ["tst/app:1"]
}
```

The `test` and `release` stages share the `build` stage, so it is built once for both:

```console runnable
$ docker buildx bake --progress=plain 2>&1 | grep -E 'RUN (echo|sh /app.sh)'
#6 [app build 2/2] RUN echo "echo hello" > /app.sh
#9 [test test 1/1] RUN sh /app.sh | grep -q hello && [ "0" = 0 ] && echo tests passed
$ docker buildx bake --progress=plain 2>&1 | grep -E 'tests passed|naming to'
#8 naming to docker.io/tst/app:1 done
#9 [test test 1/1] RUN sh /app.sh | grep -q hello && [ "0" = 0 ] && echo tests passed
#9 0.132 tests passed
$ docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E 'tst|none'
tst/app:1
```

One `RUN echo` step for the shared stage, one `naming to` line for the one target that exports, and one image when it is over. The `[ "0" = 0 ]` in the step line is `FAIL` already substituted — the progress output prints the command after the build arguments are in it, not as it was written.

Leave `output` off that test target and the difference is visible in one line:

```console runnable
$ docker buildx bake -f nocache.hcl test 2>&1 | grep -E 'naming to|unpacking'
#8 naming to moby-dangling@sha256:2685fda81d191f50bfe2293ff55c6fa7453ddf8f1a0217d918aa13af7b465706 done
#8 unpacking to moby-dangling@sha256:2685fda81d191f50bfe2293ff55c6fa7453ddf8f1a0217d918aa13af7b465706 done
$ docker image ls --filter dangling=true --format '{{.ID}} {{.Repository}}:{{.Tag}}'
2685fda81d19 <none>:<none>
```

The name BuildKit gives it says what it is: `moby-dangling@sha256:…`, an image with no tag, unpacked into the image store so it can be loaded. Run the tests on every commit and you collect one of those per run. `type=cacheonly` is what stops that — the stage is still built and still fails the build when it should, but nothing is written to the image store.

A test can also run **on** a built image. `dockerfile-inline` writes a Dockerfile inside the Bake file, and a `target:` context gives it the image to test:

```hcl
target "smoke" {
  dockerfile-inline = <<EOT
FROM app
RUN sh /app.sh | grep -q hello && echo smoke passed
EOT
  contexts = {
    app = "target:app"
  }
  output = ["type=cacheonly"]
}
```

`docker buildx bake smoke` builds `app`, runs the check on it, and exports neither:

```console runnable
$ docker buildx bake smoke --progress=plain 2>&1 | grep -E 'smoke passed|naming to'
#10 [smoke 1/2] RUN sh /app.sh | grep -q hello && echo smoke passed
#10 0.098 smoke passed
```

No `naming to` line at all, for either target: `app` is a context here rather than something asked for, and `smoke` exports nothing. And because the check is a `RUN` step, a failure is a build failure, with the exit status to match:

```console runnable
$ docker buildx bake smoke --set app.args.GREETING=bye
#9 ERROR: process "/bin/sh -c sh /app.sh | grep -q hello && echo smoke passed" did not complete successfully: exit code: 1
ERROR: target smoke: failed to solve: process "/bin/sh -c sh /app.sh | grep -q hello && echo smoke passed" did not complete successfully: exit code: 1
$ echo $?
1
```

That is the whole mechanism: `grep -q` returns non-zero, the `RUN` step fails, the build fails. There is nothing else holding it together, which is why a smoke test written this way has to be careful that the command it runs really does fail on bad output rather than merely printing something different.

## When a target fails

The targets of a group build side by side, and a failure in one does not stop the others. With a failing `test`:

```console runnable
$ docker buildx bake --set test.args.FAIL=1 --progress=plain
…
#8 naming to docker.io/tst/app:1 done
#9 ERROR: process "/bin/sh -c sh /app.sh | grep -q hello && [ \"$FAIL\" = 0 ] && echo tests passed" did not complete successfully: exit code: 1
$ echo $?
1
$ docker image ls --format '{{.Repository}}:{{.Tag}}' | grep tst
tst/app:1
```

Bake exits 1, but `tst/app:1` was still built and loaded. With `--push`, it would have been pushed. When the image must only ship after the tests pass, run them first:

```sh runnable
docker buildx bake test && docker buildx bake --push app
```

The second build reuses the cache of the first, so the shared stages are not built twice:

```console runnable
$ docker buildx bake test && docker buildx bake app --progress=plain
#5 CACHED
#6 [build 2/2] RUN echo "echo hello" > /app.sh
#6 CACHED
```

`CACHED` against the `build` stage is the tests having already built it. The `&&` is doing the gating: `bake test` exits non-zero on a failing test, so the second command never runs, and nothing is pushed. The other way is a dependency: a `smoke` target that uses `target:app` cannot pass before `app` builds, and a release stage that copies a file from the test stage cannot build before the tests pass.

```quiz
id: gate
question: "The default group holds `test`, with `output = [\"type=cacheonly\"]`, and `app`, tagged `registry.example.com/app:1`. The tests fail during `docker buildx bake --push`. What happened to `app`?"
options:
  - "Nothing was pushed: Bake stops every target when one fails"
  - text: "It may well have been pushed, because targets in a group do not wait for each other; Bake still exits 1"
    correct: true
  - "It was built but not pushed, because `--push` waits for the whole group"
  - "It was pushed, and Bake exits 0 because `test` exports nothing"
explain: "A group runs its targets side by side. To gate a push on tests, run `bake test` first, or make the release depend on the test result."
```

```command
id: smoke-only
question: Build the Bake target `smoke` in the current directory, and nothing else.
accept:
  - docker buildx bake smoke
  - docker bake smoke
pattern: '^docker (buildx )?bake smoke$'
```

```mistakes
- **Pushing a base image only so another target can use it.** `contexts = { base = "target:base" }` builds it in the same run.
- **Expecting a target used as a context to be loaded.** Only the targets you ask for are exported.
- **Putting tests and the release in one group and trusting the exit code to stop the push.** The release may already be pushed; run the tests first.
- **Leaving a test target's output at the default.** Without `type=cacheonly`, a test stage is loaded as an untagged image each run.
```

## Practice

```task
id: shared-base-image
title: A base for two images
goal: |
  The button below creates `~/lab/bake/chain` with three directories. `base/Dockerfile` installs `jq` and writes `/base.txt` from the build argument `TEAM`, and `app/Dockerfile` and `api/Dockerfile` both start with `FROM base`.

  Write `~/lab/bake/chain/docker-bake.hcl` so that:

  - a target `base` builds `base`, with `TEAM` set to `web`
  - `app` and `api` build on the result of `base`, not on an image, and are tagged `chain/app:1` and `chain/api:1`
  - a `default` group builds `app` and `api`

  Then build the group with `TEAM` set to `data` **from the command line**. No image called `base` may be loaded.
hints:
  - "`contexts = { base = \"target:base\" }` in both `app` and `api`."
  - "`docker buildx bake --set base.args.TEAM=data`"
setup: |
  mkdir -p /home/learner/lab/bake/chain/base /home/learner/lab/bake/chain/app /home/learner/lab/bake/chain/api && cd /home/learner/lab/bake/chain
  rm -f docker-bake.hcl docker-bake.override.hcl docker-bake.json compose.yaml
  printf 'FROM alpine:3.22\nARG TEAM=none\nRUN apk add --no-cache jq >/dev/null && echo "base for $TEAM" > /base.txt\n' > base/Dockerfile
  printf 'FROM base\nCMD ["sh","-c","cat /base.txt; command -v jq"]\n' > app/Dockerfile
  printf 'FROM base\nCMD ["sh","-c","echo api; cat /base.txt"]\n' > api/Dockerfile
  docker rmi chain/app:1 chain/api:1 base >/dev/null 2>&1; true
checks:
  - name: app and api take base from the target base, which sets TEAM=web
    run: cd /home/learner/lab/bake/chain && docker buildx bake --print base app api 2>/dev/null | jq -r '[.target.app.contexts.base, .target.api.contexts.base, .target.base.args.TEAM] | join(" ")'
    expect: target:base target:base web
  - name: chain/app:1 and chain/api:1 were built on a base for data
    run: docker run --rm chain/app:1 && docker run --rm chain/api:1
    expect: |-
      base for data
      /usr/bin/jq
      api
      base for data
  - name: The two images were loaded, and no image called base was
    run: 'printf "%s %s %s\n" "$(docker image ls --format ''{{.Repository}}'' | grep -cx chain/app)" "$(docker image ls --format ''{{.Repository}}'' | grep -cx chain/api)" "$(docker image ls --format ''{{.Repository}}'' | grep -cx base)"'
    expect: "1 1 0"
solution: |
  cd /home/learner/lab/bake/chain
  cat > docker-bake.hcl <<'EOF'
  group "default" {
    targets = ["app", "api"]
  }

  target "base" {
    context = "base"
    args = {
      TEAM = "web"
    }
  }

  target "app" {
    context = "app"
    contexts = {
      base = "target:base"
    }
    tags = ["chain/app:1"]
  }

  target "api" {
    context = "api"
    contexts = {
      base = "target:base"
    }
    tags = ["chain/api:1"]
  }
  EOF
  docker buildx bake --set base.args.TEAM=data
  cd ~
```

```exercise
id: smoke-target
title: A smoke test on the image
prompt: |
  `app` builds an image whose `/app.sh` prints a greeting, `hello` unless the build argument `GREETING` says otherwise. Add a target `smoke` that:

  - builds on the result of `app` through a `target:` context, with a Dockerfile written in the Bake file (`dockerfile-inline`)
  - runs `sh /app.sh` in a `RUN` step and fails unless the output contains `hello`
  - exports nothing

  Also add a group `ci` with `app` and `smoke`. The checker builds `smoke` as it is, and again with `--set app.args.GREETING=bye`, which must fail.
file: /home/learner/lab/bake/smoke/docker-bake.hcl
lang: hcl
starter: |
  target "app" {
    context = "app"
    tags    = ["smoke/app:1"]
  }
lint:
  - name: smoke uses a target context
    match: '"target:app"'
before: |
  mkdir -p /home/learner/lab/bake/smoke/app
  printf 'FROM alpine:3.22\nARG GREETING=hello\nRUN printf "echo %%s\\n" "$GREETING" > /app.sh\nCMD ["sh","/app.sh"]\n' > /home/learner/lab/bake/smoke/app/Dockerfile
checks:
  - name: smoke takes app from the target, exports nothing, and ci holds app and smoke
    run: cd /home/learner/lab/bake/smoke && docker buildx bake --print ci 2>/dev/null | jq -r '.target.smoke.contexts.app, (.target.smoke.output | map(.type) | join(",")), (.group.ci.targets | sort | join(" "))'
    expect: |-
      target:app
      cacheonly
      app smoke
  - name: smoke passes on the real app and fails when the greeting is bye
    run: cd /home/learner/lab/bake/smoke && (docker buildx bake smoke >/dev/null 2>&1 && echo pass || echo fail) && (docker buildx bake smoke --set app.args.GREETING=bye >/dev/null 2>&1 && echo pass || echo fail)
    expect: |-
      pass
      fail
solution: |
  group "ci" {
    targets = ["app", "smoke"]
  }

  target "app" {
    context = "app"
    tags    = ["smoke/app:1"]
  }

  target "smoke" {
    dockerfile-inline = <<EOT
  FROM app
  RUN sh /app.sh | grep -q hello
  EOT
    contexts = {
      app = "target:app"
    }
    output = ["type=cacheonly"]
  }
```
