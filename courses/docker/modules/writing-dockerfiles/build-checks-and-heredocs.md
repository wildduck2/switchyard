---
id: build-checks-and-heredocs
title: Build checks and heredocs
summary: Docker can review your Dockerfile for you. Learn to run the built-in build checks, read and fix their warnings, turn them into errors in CI, and write multi-line steps and files with heredocs instead of long chains of `&& \`.
minutes: 13
objectives:
  - Lint a Dockerfile with `docker build --check` and fix the most common rules
  - Configure checks with the `# check=` directive, including failing the build on warnings
  - Write multi-line `RUN` steps and inline files with heredocs, and control variable expansion in them
sources:
  - title: Checking your build configuration
    url: https://docs.docker.com/build/checks/
  - title: Build checks reference
    url: https://docs.docker.com/reference/build-checks/
  - title: "Dockerfile reference: here-documents"
    url: https://docs.docker.com/reference/dockerfile/#here-documents
resources:
  - title: "JSONArgsRecommended"
    url: https://docs.docker.com/reference/build-checks/json-args-recommended/
    kind: reference
    note: "The rule behind the most common warning, with the signal-handling reason it exists."
  - title: "LegacyKeyValueFormat"
    url: https://docs.docker.com/reference/build-checks/legacy-key-value-format/
    kind: reference
    note: "Why ENV KEY value is deprecated in favour of ENV KEY=value."
  - title: "Introduction to heredocs in Dockerfiles"
    url: https://www.docker.com/blog/introduction-to-heredocs-in-dockerfiles/
    kind: article
    note: "The Docker blog post that introduced heredocs, with examples for scripts and inline files."
  - title: "hadolint"
    url: https://github.com/hadolint/hadolint
    kind: tool
    note: "A second opinion: lints Dockerfile structure and runs ShellCheck on RUN commands."
---

## Let Docker review your Dockerfile

BuildKit ships with a set of **build checks**: rules that catch mistakes and outdated syntax. They run during every build and print warnings at the end. To run only the checks, without building, add `--check`:

```sh
mkdir -p /root/lab/m04/lintdemo && cd /root/lab/m04/lintdemo
printf 'FROM alpine:3.22 as base\nENV APP_HOME /app\nARG DB_PASSWORD=secret\nWORKDIR $APP_HOME\nCMD echo "lint me"\n' > Dockerfile
docker build --check .
```

```console
$ docker build --check .
WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as base
   2 |     ENV APP_HOME /app
--------------------
WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
"ENV key=value" should be used instead of legacy "ENV key value" format
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD")
WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
```

Each warning names the rule, links to its explanation and points at the line. `docker build --check` exits with code 1 when it finds anything, so it works as a CI step.

The rules you will meet most:

| Rule | Fix |
| --- | --- |
| `JSONArgsRecommended` | exec form: `CMD ["echo", "lint me"]` |
| `FromAsCasing` | match the casing: `FROM alpine:3.22 AS base` |
| `LegacyKeyValueFormat` | `ENV APP_HOME=/app` |
| `SecretsUsedInArgOrEnv` | use a build secret ([[buildkit-builds]]), not `ARG` or `ENV` |
| `UndefinedVar` | define the variable with `ARG` or `ENV` before using it |
| `WorkdirRelativePath` | give `WORKDIR` an absolute path |
| `StageNameCasing` | lowercase stage names: `AS build` |

```quiz
id: check-exit
question: How do you make a CI pipeline fail when a Dockerfile has check warnings, without building it?
options:
  - "`docker build --quiet .`"
  - text: "Run `docker build --check .`, which exits non-zero on warnings"
    correct: true
  - "`docker build --lint=strict .`"
  - Warnings can never fail a pipeline
explain: "`--check` evaluates the rules only and returns exit code 1 if any fire. The `# check=error=true` directive does the same for real builds."
```

## Configuring checks

A **parser directive** on the first lines of the Dockerfile controls the checks for everyone who builds it:

```dockerfile
# check=skip=JSONArgsRecommended,StageNameCasing
# check=error=true
FROM alpine:3.22
```

- `skip=` turns off the listed rules, for example a rule you disagree with for a good reason.
- `error=true` turns every warning into a **build failure**:

```console
$ docker build -t strict .
ERROR: failed to build: failed to solve: lint violation found for rules: JSONArgsRecommended
```

Many projects also start with `# syntax=docker/dockerfile:1`, which tells BuildKit to fetch the latest stable Dockerfile frontend before building, so everyone gets the same features and rules. It needs access to Docker Hub.

## Heredocs

Long `RUN` steps are traditionally chained with `&& \`. A **heredoc** lets you write the script as it would look in a file:

```dockerfile
RUN <<EOF
set -e
mkdir -p /srv/data
echo "first line" > /srv/data/steps.txt
echo "second line" >> /srv/data/steps.txt
EOF
```

The whole block runs as one `RUN` step, so one layer. `set -e` stops at the first failing command, just like `&&` did.

`COPY` accepts heredocs too, to create a file without keeping it in your project:

```dockerfile
ENV NAME=docker
COPY <<EOF /etc/app.conf
name=$NAME
EOF
COPY <<"EOF" /raw.txt
name=$NAME
EOF
```

In the first file, `$NAME` is replaced by `docker` at build time. Quoting the delimiter, `<<"EOF"`, turns expansion off, so `/raw.txt` contains the literal text `name=$NAME`. `COPY --chmod=755 <<EOF /usr/local/bin/start.sh` creates an executable script in one step.

```quiz
id: heredoc-quote
question: "With `ENV NAME=docker`, what does `COPY <<\"EOF\" /f.txt` followed by `hello $NAME` and `EOF` write?"
options:
  - "`hello docker`"
  - text: "`hello $NAME`"
    correct: true
  - "`hello `"
  - The build fails
explain: A quoted delimiter disables variable expansion inside the heredoc.
```

```command
id: check-cmd
question: Run the build checks for the Dockerfile in the current folder, without building an image.
accept:
  - docker build --check .
  - docker buildx build --check .
pattern: '^docker (buildx )?build --check \.$'
```

```mistakes
- **Ignoring warnings because the build works.** `JSONArgsRecommended` and `SecretsUsedInArgOrEnv` point at real bugs.
- **Skipping rules globally to silence one line.** Fix the line, or skip the one rule with a comment explaining why.
- **Forgetting `set -e` in a `RUN` heredoc.** Without it, a failing command in the middle is ignored.
- **Expecting `<<"EOF"` to expand variables.** Quote the delimiter only when you want the text as it is.
```

## Practice

```exercise
id: lint-fix
title: Make the checks pass
prompt: |
  This Dockerfile works but triggers three build checks. Fix it until `docker build --check .` reports nothing, **keeping its behaviour**: the stage is still named `base`, the working directory is still `/app`, and the container still prints `lint me`.
file: /root/lab/m04/lint/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 as base
  ENV APP_HOME /app
  WORKDIR $APP_HOME
  CMD echo "lint me"
lint:
  - name: CMD in exec form
    match: '^CMD \['
  - name: ENV uses KEY=value
    match: '^ENV APP_HOME=/app'
checks:
  - name: docker build --check passes
    run: cd /root/lab/m04/lint && docker build --check . >/dev/null 2>&1 && echo clean
    expect: clean
  - name: The behaviour is unchanged
    run: cd /root/lab/m04/lint && docker build -q -t lint-check . >/dev/null && echo "$(docker image inspect -f '{{.Config.WorkingDir}}' lint-check) $(docker run --rm lint-check)"
    expect: /app lint me
  - name: The stage is still named base
    run: grep -ciE '^FROM alpine:3\.22 AS base$' /root/lab/m04/lint/Dockerfile
    expect: "1"
solution: |
  FROM alpine:3.22 AS base
  ENV APP_HOME=/app
  WORKDIR $APP_HOME
  CMD ["echo", "lint me"]
```

```task
id: heredoc-demo
title: A script from a heredoc
goal: |
  In `/root/lab/m04/heredoc`, write a Dockerfile based on `alpine:3.22` that creates `/app/hello.sh` **with a `COPY` heredoc**, containing a script that prints `hello from a heredoc`. The image runs that script by default. Build it as `heredoc-demo`, with no build check warnings.
hints:
  - "`COPY <<EOF /app/hello.sh`, the script lines, then `EOF` on its own line."
  - "`CMD [\"sh\", \"/app/hello.sh\"]`"
checks:
  - name: The image prints the message
    run: docker run --rm heredoc-demo
    expect: hello from a heredoc
  - name: The Dockerfile uses a COPY heredoc and passes the checks
    run: cd /root/lab/m04/heredoc && grep -cE '^COPY .*<<' Dockerfile && docker build --check . >/dev/null 2>&1 && echo clean
    match: '[1-9]\d*\nclean'
solution: |
  mkdir -p /root/lab/m04/heredoc && cd /root/lab/m04/heredoc
  cat > Dockerfile <<'OUTER'
  FROM alpine:3.22
  COPY <<EOF /app/hello.sh
  echo "hello from a heredoc"
  EOF
  CMD ["sh", "/app/hello.sh"]
  OUTER
  docker build -t heredoc-demo .
  cd /root
```
