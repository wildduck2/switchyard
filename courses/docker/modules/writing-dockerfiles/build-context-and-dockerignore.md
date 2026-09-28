---
id: build-context-and-dockerignore
title: Build context and .dockerignore
summary: Every build starts by sending files to the builder. Send too much and builds get slow, images get bloated, and secrets leak into layers. Learn what the build context contains, how `.dockerignore` patterns really match, and how to keep one ignore file per Dockerfile.
minutes: 13
objectives:
  - Explain what the build context is and why its size matters
  - Write `.dockerignore` patterns with `*`, `**`, `?` and `!` exceptions, and know where they match
  - Use a Dockerfile-specific ignore file
  - Keep secrets and bulky folders out of the context
sources:
  - title: Build context
    url: https://docs.docker.com/build/concepts/context/
  - title: "Build context: .dockerignore files"
    url: https://docs.docker.com/build/concepts/context/#dockerignore-files
  - title: "Best practices: exclude with .dockerignore"
    url: https://docs.docker.com/build/building/best-practices/#exclude-with-dockerignore
resources:
  - title: "moby/patternmatcher"
    url: https://github.com/moby/patternmatcher
    kind: tool
    note: "The source of truth for how .dockerignore patterns are matched, including ** and ! exceptions."
  - title: "filepath.Match (Go)"
    url: https://pkg.go.dev/path/filepath#Match
    kind: reference
    note: "The glob rules .dockerignore is built on: what *, ? and character classes match."
  - title: "Build secrets"
    url: https://docs.docker.com/build/building/secrets/
    kind: docs
    note: "If a build really needs a credential, pass it as a secret instead of copying it in. [[buildkit-builds]] covers it."
---

## What the builder sees

`docker build .` does not give the builder your disk. The folder you named is the **context**, and the builder fetches from it the files that `COPY` and `ADD` ask for. The builder can be a process on your machine, or on a remote server, so it only knows what it received. With `COPY . .`, that is the whole folder.

Sending a whole project folder usually includes things no image needs:

- `node_modules/`, `.venv/`, `target/`: dependencies the build installs itself.
- `.git/`: the entire history of the repository.
- logs, build output, editor files.
- **secrets**: `.env` files, keys, credentials.

They slow every build down, and with a careless `COPY . .` they end up in a layer of the image, where anyone who pulls it can read them.

```diagram build-flow
```

```quiz
id: why-ignore
question: Your project folder contains a 2 GB `data/` directory the image never uses, and the Dockerfile has `COPY . .`. What does it cost if you do not ignore it?
options:
  - text: Nothing, because the app never reads it
    why: "`COPY . .` copies everything the ignore file does not exclude."
  - text: The folder is sent to the builder on every build and copied into the image
    correct: true
  - The build fails
  - Only disk space on the registry
explain: "The builder fetches what `COPY` and `ADD` ask for, and `COPY . .` asks for the whole folder. `.dockerignore` is how you leave `data/` out."
```

## .dockerignore

A `.dockerignore` file at the **root of the context** lists paths to leave out, one pattern per line:

```text
# dependencies and history
node_modules
.git

# secrets and logs, at any depth
**/*.env
**/*.log

# but keep this one
!keep.log
```

The rules, which follow Go's `filepath.Match` plus Docker's `**`:

| Pattern | Matches |
| --- | --- |
| `node_modules` | the file or folder `node_modules` at the root of the context |
| `*.env` | `.env` files **at the root only** |
| `**/*.env` | `.env` files at any depth, including the root |
| `logs/` | the folder `logs` at the root, and everything in it |
| `temp?` | `tempa`, `tempb`… at the root |
| `!keep.log` | an exception: put `keep.log` back after an earlier pattern removed it |
| `# …` | a comment, when `#` is the first character |

The one that surprises everyone is `*` not crossing folders. With only `*.env`, `secret.env` is excluded but `config/prod.env` still goes to the builder:

```console
$ cat .dockerignore
*.env
logs/
$ docker run --rm ctx-test find /ctx -type f | sort
/ctx/.dockerignore
/ctx/Dockerfile
/ctx/app.txt
/ctx/config/prod.env
```

Later lines win over earlier ones, which is how `!` exceptions work: exclude a whole category, then bring back the one file you need.

```quiz
id: star-depth
question: "`.dockerignore` contains `*.log`. Which file is still sent to the builder?"
options:
  - "`debug.log`"
  - text: "`logs/debug.log`"
    correct: true
  - "`app.log`"
  - None of them
explain: A single `*` does not match across folders. Use `**/*.log` for every depth.
```

## One ignore file per Dockerfile

Projects with several Dockerfiles often need different contexts: a test image needs the tests, the production image does not. Put an ignore file **next to the Dockerfile**, named after it, and it takes precedence over the root `.dockerignore`:

```text
docker/
├── build.Dockerfile
├── build.Dockerfile.dockerignore
├── test.Dockerfile
└── test.Dockerfile.dockerignore
```

```tip Copy what you need, not everything
`.dockerignore` is the safety net. The first line of defense is to `COPY` specific files and folders, such as `COPY package.json package-lock.json ./` and `COPY src/ ./src/`, instead of `COPY . .`. It is also the key to good caching, in the next lesson.
```

```command
id: ignore-all-env
question: Write the `.dockerignore` line that excludes every file ending in `.env`, in any folder of the context.
accept:
  - "**/*.env"
pattern: '^\*\*/\*\.env$'
```

```mistakes
- **Using `*.env` and assuming it is recursive.** Only the root is matched. Use `**/*.env`.
- **Putting `.dockerignore` next to the Dockerfile but outside the context.** The root ignore file must be at the root of the context.
- **Relying on `.dockerignore` for secrets you then `COPY . .` anyway.** Test it: build, then list the files in the image.
- **Ignoring files the build needs**, such as the lockfile, and wondering why `COPY` fails with `not found`.
```

## Practice

```task
id: ctx-demo
title: Keep secrets and logs out
goal: |
  In `/root/lab/m04/ctx`, create `app.txt`, `secret.env` and `logs/debug.log`. Write a `.dockerignore` that excludes `.env` files and the `logs` folder, and a Dockerfile based on `alpine:3.22` that copies the whole context to `/ctx/`. Build it as `ctx-demo`.
hints:
  - "`mkdir -p /root/lab/m04/ctx/logs`, then `touch` the three files."
checks:
  - name: app.txt is in the image, secret.env and logs are not
    run: docker run --rm ctx-demo sh -c 'test -f /ctx/app.txt && test ! -e /ctx/secret.env && test ! -e /ctx/logs && echo ok'
    expect: ok
  - name: The files were ignored, not deleted from the project
    run: test -f /root/lab/m04/ctx/secret.env && test -f /root/lab/m04/ctx/logs/debug.log && echo still-there
    expect: still-there
solution: |
  mkdir -p /root/lab/m04/ctx/logs && cd /root/lab/m04/ctx
  touch app.txt secret.env logs/debug.log
  printf '*.env\nlogs/\n' > .dockerignore
  printf 'FROM alpine:3.22\nCOPY . /ctx/\n' > Dockerfile
  docker build -t ctx-demo .
  cd /root
```

```exercise
id: ignore-file
title: Write a thorough .dockerignore
prompt: |
  `/root/lab/m04/project` holds a small app. Write its `.dockerignore` so that the builder receives **only** what the image needs:

  - no `node_modules` folder
  - no `.env` files, at any depth
  - no `.log` files, at any depth, **except** `keep.log` at the root
  - no `dist` folder

  The checker builds an image that copies the whole context and lists what arrived.
file: /root/lab/m04/project/.dockerignore
lang: shell
starter: |
  # keep the build context small and free of secrets
lint:
  - name: Uses ** for files at any depth
    match: '\*\*/'
  - name: Has an exception for keep.log
    match: '^!\s*/?keep\.log'
before: |
  cd /root/lab/m04/project
  mkdir -p src config node_modules/left-pad dist logs
  touch src/index.js package.json config/prod.env .env node_modules/left-pad/index.js dist/bundle.js logs/app.log src/debug.log keep.log
  printf 'FROM alpine:3.22\nCOPY . /ctx/\nCMD ["find", "/ctx", "-type", "f"]\n' > Dockerfile
  docker build -q -t ignore-check . >/dev/null 2>&1
checks:
  - name: The image received exactly the files it needs
    run: docker run --rm ignore-check | sort | tr '\n' ' '
    expect: /ctx/.dockerignore /ctx/Dockerfile /ctx/keep.log /ctx/package.json /ctx/src/index.js
solution: |
  # keep the build context small and free of secrets
  node_modules
  dist
  **/*.env
  **/*.log
  !keep.log
```
