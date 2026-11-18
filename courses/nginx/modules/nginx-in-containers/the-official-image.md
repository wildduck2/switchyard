---
id: the-official-image
title: "The official image"
summary: "The nginx image on Docker Hub, from the outside in: who builds it, its tags for mainline and stable, Debian and Alpine, slim, perl and otel, which of them move and how to pin a digest, what is inside (nginx.org's packages in the same layout as the node, logs linked to the container's output, the user nginx with uid 101), what docker image inspect says about its entrypoint, command, stop signal and port, and what the Alpine image's smaller size costs."
minutes: 35
objectives:
  - "Choose among the official image's tags: mainline and stable, Debian and Alpine, alpine-slim, perl and otel"
  - "Pin an image by version and by digest, and say which tags move and when"
  - "Find nginx.org's packages, the node's layout, the log links and the nginx user inside the image"
  - "Read the image's entrypoint, command, stop signal, port and environment with docker image inspect"
  - "Weigh the Debian image against Alpine's smaller size and its musl C library"
sources:
  - title: "Docker Hub: nginx, the official image"
    url: https://hub.docker.com/_/nginx
  - title: "docker-nginx: the mainline Debian Dockerfile"
    url: https://github.com/nginx/docker-nginx/blob/master/mainline/debian/Dockerfile
  - title: "docker-nginx: the mainline Alpine Dockerfile"
    url: https://github.com/nginx/docker-nginx/blob/master/mainline/alpine/Dockerfile
  - title: "docker-nginx: the mainline alpine-slim Dockerfile"
    url: https://github.com/nginx/docker-nginx/blob/master/mainline/alpine-slim/Dockerfile
  - title: "Docker Official Images: the nginx tag list"
    url: https://github.com/docker-library/official-images/blob/master/library/nginx
  - title: "Docker Official Images: the Alpine variant's description"
    url: https://github.com/docker-library/docs/blob/master/.template-helpers/variant-alpine.md
  - title: "nginx-unprivileged: README"
    url: https://github.com/nginx/docker-nginx-unprivileged
resources:
  - title: "Docker Official Images: the nginx image's documentation source"
    url: https://github.com/docker-library/docs/blob/master/nginx/content.md
    kind: docs
    note: "The text of the Docker Hub page, with the sections on templates, read-only mode and running as non-root."
  - title: "docker-nginx: README"
    url: https://github.com/nginx/docker-nginx
    kind: docs
    note: "Where the Dockerfiles and entrypoint scripts live, and how they are generated for each variant."
---

## Where the image comes from

Every module so far ran nginx from nginx.org's packages on the node. This module runs the same nginx in containers, on the node's Docker Engine (the `docker` add-on: Engine 29.8.1 with Buildx and Compose). The learner is in the group `docker`, so no command here needs `sudo`.

The image is `nginx` on Docker Hub, short for `docker.io/library/nginx`. It is a Docker Official Image, and two parties make it:

- **The NGINX team** writes the Dockerfiles and entrypoint scripts in [nginx/docker-nginx](https://github.com/nginx/docker-nginx), one folder per branch and variant: `mainline/debian`, `mainline/alpine`, `mainline/alpine-slim`, the same for `stable`, and `-perl` and `-otel` folders beside them.
- **Docker's official-images program** builds them for every architecture and publishes them under the tags listed in one file, [library/nginx](https://github.com/docker-library/official-images/blob/master/library/nginx).

The packages inside are nginx.org's, the same ones the node has. [[installing-and-running]] put the image in its table of ways to get nginx; this lesson opens it.

## Tags and variants

The tag list for nginx 1.31.8 mainline and 1.30.6 stable, from `library/nginx`:

| Variant | Mainline tags | Stable tags | Base | Adds | amd64 download |
| --- | --- | --- | --- | --- | --- |
| Debian | `1.31.8`, `1.31`, `1`, `mainline`, `latest`, and the same with `-trixie` | `1.30.6`, `1.30`, `stable`, and with `-trixie` | `debian:trixie-slim` | nginx, the njs, acme, geoip, image-filter and xslt modules, `envsubst`, curl | 63.9 MB |
| Debian perl | `1.31.8-perl`, `perl`, ... | `1.30.6-perl`, `stable-perl`, ... | the Debian image | the perl module | 76.1 MB |
| Debian otel | `1.31.8-otel`, `otel`, ... | `1.30.6-otel`, `stable-otel`, ... | the Debian image | the otel module | 67.7 MB |
| Alpine | `1.31.8-alpine`, `alpine`, ..., and with `-alpine3.24` | `1.30.6-alpine`, `stable-alpine`, ... | the alpine-slim image | the same modules as Debian, curl, CA certificates | 26.3 MB |
| Alpine perl, otel | `1.31.8-alpine-perl`, `1.31.8-alpine-otel`, ... | `1.30.6-alpine-perl`, ... | the Alpine image | perl or otel | 36.6 MB, 43.3 MB |
| alpine-slim | `1.31.8-alpine-slim`, `alpine-slim`, ... | `1.30.6-alpine-slim`, ... | `alpine:3.24` | nginx alone, `envsubst`, time zone data | 5.8 MB |

The sizes are Docker Hub's compressed downloads for amd64 on 2026-11-18; unpacked, an image takes more. Read the table this way:

- **Mainline is `latest`.** As on nginx.org, mainline is the branch the NGINX team recommends; `stable` gets only fixes. `latest` and `mainline` name the same image.
- **"slim" exists only for Alpine.** The Debian images start from `debian:trixie-slim`, but there is no Debian `-slim` nginx tag. `alpine-slim` is nginx without the module packages and without curl: the base the full Alpine image is built `FROM`.
- **perl and otel are separate** because few need them and they are large: the perl module brings a Perl interpreter, the otel module its OpenTelemetry libraries. The otel images are built for amd64 and arm64 only; every other variant for eight architectures, from 32-bit ARM to s390x.
- **The `-trixie` and `-alpine3.24` names** say which distribution release is under nginx. A tag without it moves to the next release when the image does (Debian 14, Alpine 3.25); a tag with it does not.

## Tags that move

A tag is a name that points at an image, and the registry may point it somewhere else at any time. Every tag in the table moves, at different speeds:

| Tag | Moves when |
| --- | --- |
| `latest`, `mainline`, `1`, `1.31` | Each mainline release: 1.31.9 takes them |
| `stable`, `1.30` | Each stable release, and `stable` jumps a branch once a year |
| `1.31.8` | The image is rebuilt with the same nginx: a Debian or Alpine security update, a fixed entrypoint script |
| `1.31.8@sha256:...` | Never: a digest names the content itself |

So `1.31.8` pins the nginx version but not the bytes. Pull the image (the setup of every task in this module does the same, and pulls only when the image is missing, since Docker Hub limits how often an address may pull):

```console runnable
$ docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8
docker.io/library/nginx:1.31.8
```
<!-- capture: the full reference pull -q prints; nothing at all when the image was already present -->

- **`docker image inspect X > /dev/null 2>&1`** succeeds when the image is already here, and `||` runs the pull only when it is not.
- **`docker pull -q`** prints only the full reference: registry `docker.io`, namespace `library` (the official images' namespace), name and tag.

Its digest:

```console runnable
$ docker image inspect -f '{{index .RepoDigests 0}}' nginx:1.31.8
nginx@sha256:165ddde8751e75a1c907d24ef10d9f6deb08b57e0fe56caf67512486aff76d82
```
<!-- capture: the digest the node pulled; it changes whenever the tag is rebuilt, so the text never relies on its value -->

- **`RepoDigests`** lists the digests the image has in registries it came from. This one is the digest of the image index: the list that points at one image per architecture, so the same digest works on amd64 and arm64.
- **`sha256:165d...`** is the SHA-256 of that index. A different index, even one with a single changed byte, has a different digest, which is why a digest cannot move.

A reference may carry both a tag and a digest; the digest decides, and the tag is there for people to read:

```console runnable
$ d=$(docker image inspect -f '{{index .RepoDigests 0}}' nginx:1.31.8); docker run --rm --entrypoint nginx "nginx:1.31.8@${d#*@}" -v
nginx version: nginx/1.31.8
```
<!-- capture: nginx -v from the image run by tag and digest -->

- **`${d#*@}`** is the shell's prefix removal: everything up to `@` goes, leaving `sha256:...`.
- **`--entrypoint nginx`** runs `nginx` directly in place of the image's entrypoint script, which the next lesson takes apart; **`-v`** is then nginx's argument.
- **`--rm`** removes the container when it exits.

In production, write `nginx:1.31.8@sha256:...` in the Dockerfile or Compose file, and let a bot (Renovate or Dependabot) propose the new digest when the tag is rebuilt, so a rebuild reaches you as a change you review. The [nginx-unprivileged README](https://github.com/nginx/docker-nginx-unprivileged) says the same of its own tags: they are rebuilt every week, so pin a digest.

## What is inside

The Debian image is `debian:trixie-slim` with nginx.org's packages installed, so its layout is the node's. Compare the two builds:

```console runnable
$ diff <(nginx -V 2>&1 | grep -o -- '--with-[a-z0-9_]*' | sort) <(docker run --rm --entrypoint nginx nginx:1.31.8 -V 2>&1 | grep -o -- '--with-[a-z0-9_]*' | sort) && echo "same build options"
same build options
```
<!-- capture: the node's nginx and the image's nginx have the same --with options -->

- **`nginx -V`** prints the version and the `configure` arguments, on standard error, hence `2>&1`.
- **`grep -o -- '--with-[a-z0-9_]*'`** keeps each `--with-` option's name: `--with-http_v2_module`, `--with-stream`, `--with-compat` and the rest. `--` ends grep's options, so the pattern may start with dashes.
- **`<(...)`** is bash's process substitution: each side becomes a file `diff` can read. No difference: the same modules compiled in, the same paths.

The module packages, as files:

```console runnable
$ diff <(ls /usr/lib/nginx/modules | grep -v -- -debug) <(docker run --rm --entrypoint ls nginx:1.31.8 /usr/lib/nginx/modules | grep -v -- -debug)
6d5
< ngx_otel_module.so
```
<!-- capture: the only difference is the otel module, which the node has and the plain image does not; check the line numbers diff prints -->

- The image has the same dynamic modules as the node, njs, acme, geoip, image-filter and xslt, except **otel**, which is the `-otel` variant's job. The `-debug` files are the same modules built for `nginx-debug`.
- As on the node, they are **installed, not loaded**: the image's `nginx.conf` has no `load_module` line. A container that uses njs adds one, as the next lesson does.

The rest of the layout, the user and the logs:

```console runnable
$ docker run --rm --entrypoint sh nginx:1.31.8 -c 'ls /etc/nginx /etc/nginx/conf.d; id nginx; ls -l /var/log/nginx; head -n 6 /etc/nginx/nginx.conf'
/etc/nginx:
conf.d
fastcgi_params
mime.types
modules
nginx.conf
scgi_params
uwsgi_params

/etc/nginx/conf.d:
default.conf
uid=101(nginx) gid=101(nginx) groups=101(nginx)
total 0
lrwxrwxrwx 1 root root 11 Nov 12 10:31 access.log -> /dev/stdout
lrwxrwxrwx 1 root root 11 Nov 12 10:31 error.log -> /dev/stderr

user  nginx;
worker_processes  auto;

error_log  /var/log/nginx/error.log notice;
pid        /run/nginx.pid;
```
<!-- capture: the file list, uid and gid 101, the two links and their dates, and the first lines of nginx.conf (the packaged file starts with an empty line) -->

- **`/etc/nginx`** holds what the node's does: `nginx.conf`, `conf.d/default.conf`, `mime.types`, the `*_params` files, and `modules`, a link to `/usr/lib/nginx/modules`. No `sites-enabled`.
- **`uid=101(nginx) gid=101(nginx)`**: the Dockerfile makes the user with fixed numbers (`useradd --system ... --uid 101 nginx`), and the Alpine images use the same numbers since 1.17.0, so a volume's ownership means the same in both. Its home is `/nonexistent` and its shell `/bin/false`.
- **`access.log -> /dev/stdout`, `error.log -> /dev/stderr`**: the Dockerfile's `ln -sf` lines. nginx still writes to the files its configuration names, and the writes land on the container's output streams, which Docker collects. [[logging]] showed `error_log stderr;`; these links do the same for an unchanged configuration.
- **`nginx.conf`** is the packaged file, as on the node: `user nginx`, `worker_processes auto`, the error log at `notice`, the pid file in `/run`, and the `http` block that includes `conf.d/*.conf`.

## What docker image inspect says

The image's configuration holds what a container starts with:

```console runnable
$ docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}} {{.Config.StopSignal}} {{json .Config.ExposedPorts}} {{json .Config.User}}' nginx:1.31.8
["/docker-entrypoint.sh"] ["nginx","-g","daemon off;"] SIGQUIT {"80/tcp":{}} ""
```
<!-- capture: entrypoint, command, stop signal, exposed port and the empty user -->

- **`Entrypoint` `["/docker-entrypoint.sh"]`**: the script every container starts with, the next lesson's subject. It gets the command as its arguments.
- **`Cmd` `["nginx","-g","daemon off;"]`**: the default command. `-g 'daemon off;'` keeps nginx in the foreground, as in [[installing-and-running]]; a command given after the image name in `docker run` replaces it.
- **`StopSignal` `SIGQUIT`**: what `docker stop` sends: nginx's graceful shutdown, where Docker's default would be `SIGTERM`, nginx's fast one. The fourth lesson of this module times both.
- **`ExposedPorts` `80/tcp`**: documentation of the port nginx listens on; it publishes nothing by itself.
- **`User` `""`**: the container starts as root. The master needs root for `user nginx` to switch the workers; the fifth lesson runs without it.

And the environment:

```console runnable
$ docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' nginx:1.31.8
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
NGINX_VERSION=1.31.8
NJS_VERSION=1.0.2
NJS_RELEASE=1~trixie
ACME_VERSION=0.4.1
PKG_RELEASE=1~trixie
DYNPKG_RELEASE=1~trixie
```
<!-- capture: the ENV lines of the image -->

The `ENV` lines of the Dockerfile, used to pick the package versions when it was built. They stay in every container: a Dockerfile `FROM nginx:1.31.8` can use `${NGINX_VERSION}`, as the last lesson's module build does.

## Size, Alpine and musl

Pull the module's second image, the unprivileged Alpine one the fifth lesson runs (and the only other image this module pulls):

```console runnable
$ docker image inspect nginx/nginx-unprivileged:1.31.8-alpine > /dev/null 2>&1 || docker pull -q nginx/nginx-unprivileged:1.31.8-alpine
docker.io/nginx/nginx-unprivileged:1.31.8-alpine

$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep -E '^nginx' | sort
nginx/nginx-unprivileged:1.31.8-alpine 58.1MB
nginx:1.31.8 196MB
```
<!-- capture: the two sizes as this Docker Engine reports them; the Alpine image must be the smaller by about three times -->

- **`nginx/nginx-unprivileged`** is maintained by the NGINX team beside the official image, from the same packages, with the changes for running as a normal user; the fifth lesson reads them. Its README says releases before 1.31.7 and 1.30.6 are under the older name `nginxinc/nginx-unprivileged`.
- **The sizes** are what the images take on this machine. The Alpine image is about a third of the Debian one: Alpine's base is about 5 MB, Debian's slim base far more.

What the size costs is the C library:

```console runnable
$ docker run --rm --entrypoint ldd nginx/nginx-unprivileged:1.31.8-alpine /usr/sbin/nginx
	/lib/ld-musl-x86_64.so.1 (0x7f2c8e5b0000)
	libpcre2-8.so.0 => /usr/lib/libpcre2-8.so.0 (0x7f2c8e4f0000)
	libssl.so.3 => /usr/lib/libssl.so.3 (0x7f2c8e430000)
	libcrypto.so.3 => /usr/lib/libcrypto.so.3 (0x7f2c8dfc0000)
	libz.so.1 => /usr/lib/libz.so.1 (0x7f2c8dfa0000)
	libc.musl-x86_64.so.1 => /lib/ld-musl-x86_64.so.1 (0x7f2c8e5b0000)

$ docker run --rm --entrypoint ldd nginx:1.31.8 /usr/sbin/nginx | grep libc
	libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007f6a1c200000)
```
<!-- capture: the libraries each nginx links; the architecture in the names (x86_64 or aarch64) and the addresses depend on the machine -->

- **`ldd`** lists the shared libraries a program loads. The Alpine nginx loads **musl** (`ld-musl-...so.1`), the Debian one **glibc** (`libc.so.6`). PCRE2, OpenSSL and zlib are there in both.
- **The addresses** change on every run: the kernel loads libraries at random places.

The Docker Official Images description of every Alpine variant states the trade: Alpine "is much smaller than most distribution base images (~5MB)", and "The main caveat to note is that it does use musl libc instead of glibc and friends, so software will often run into issues depending on the depth of their libc requirements/assumptions". For nginx that means:

- **nginx itself** is built and tested on musl by nginx.org, and serves the same.
- **What you add** must be built for musl: a dynamic module compiled on Debian does not load into the Alpine image, and the last lesson builds modules for the image they go into.
- **Names in the configuration** that nginx looks up at start-up (a `proxy_pass` or `server` host without `resolve`) go through the C library's resolver, which reads `/etc/hosts` and `/etc/resolv.conf` with musl's rules, not glibc's. nginx's own `resolver` is nginx's code and the same on both.
- **Tools**: Alpine's shell and utilities are BusyBox. `bash` is not there; `sh`, `grep` and `wget` are, in simpler forms.

When size matters (many nodes pulling at once, a slow registry), Alpine; when the image grows with your own tools, or a module or library assumes glibc, Debian. `alpine-slim` suits an nginx that needs no module and no curl: 5.8 MB, at the price of a health check that uses BusyBox's `wget`.

```mistakes
- **`nginx:latest` in production.** It becomes the next mainline release, and the next Debian release, without a change on your side.
- **Pinning `1.31.8` and calling it reproducible.** The tag is rebuilt for distribution updates; pin the digest.
- **Expecting the `otel` module in the plain image.** It is only in the `-otel` variants, built for amd64 and arm64.
- **Copying a module built on Debian into the Alpine image.** It links glibc; build it against musl, in the same image family.
- **Expecting modules to be loaded.** They are installed, as on the node; add `load_module`.
```

## Practice

```quiz
id: oi-pin
question: "Which reference names the same image bytes next year as today?"
options:
  - "`nginx:latest`"
  - "`nginx:1.31`"
  - "`nginx:1.31.8`"
  - text: "`nginx:1.31.8@sha256:...`"
    correct: true
explain: "Every tag can move: `1.31.8` too, when the image is rebuilt for a distribution update. A digest is the hash of the content."
```

```quiz
id: oi-slim
question: "You want njs in an Alpine image. Which tag?"
options:
  - "`1.31.8-alpine-slim`"
  - text: "`1.31.8-alpine`"
    correct: true
  - "`1.31.8-slim`"
  - "`1.31.8-otel`"
explain: "alpine-slim is nginx alone; the full Alpine image adds the module packages. There is no Debian `-slim` tag."
```

```quiz
id: oi-otel
question: "A team runs nginx on 32-bit ARM boards and wants OpenTelemetry tracing from the official image. What do they find?"
options:
  - "The otel module in every tag"
  - text: "The `-otel` images are built for amd64 and arm64 only"
    correct: true
  - "The otel module in `alpine-slim`"
  - "The otel module loaded by default"
explain: "The other variants cover eight architectures; otel two."
```

```quiz
id: oi-logs
question: "In the image, what is `/var/log/nginx/access.log`?"
options:
  - "A file that grows until the container is removed"
  - text: "A link to `/dev/stdout`, so access log lines go to the container's output, which Docker collects"
    correct: true
  - "A link to `/dev/null`"
  - "A named pipe read by the entrypoint"
explain: "And `error.log` links to `/dev/stderr`. nginx's configuration still names the files."
```

```quiz
id: oi-inspect
question: "`docker image inspect` shows `StopSignal` `SIGQUIT`. What does `docker stop` therefore ask of nginx?"
options:
  - "A fast shutdown that closes connections at once"
  - text: "A graceful shutdown: the workers finish the requests in progress"
    correct: true
  - "A reload"
  - "Nothing; Docker always sends SIGKILL"
explain: "QUIT is nginx's graceful shutdown; TERM, Docker's default for images that set no signal, is the fast one."
```

```quiz
id: oi-musl
question: "Which of these change between the Debian and the Alpine image? Choose all that apply."
options:
  - text: "The C library nginx links, glibc or musl"
    correct: true
  - text: "Whether a module built on Debian loads"
    correct: true
  - "nginx's own `resolver` code"
  - "The nginx user's uid"
explain: "nginx's resolver is its own code, and both images use uid 101 since 1.17.0."
```

```task
id: oi-pinned
title: Run a pinned container
goal: |
  Start a container named `pinned` from the `nginx:1.31.8` image that is on the node, referred to by its digest (a reference with `@sha256:`), with nginx's port 80 published on `127.0.0.1:8092`, running in the background. `http://127.0.0.1:8092/` must answer nginx's welcome page.
setup: |
  @include shared/nginx-image.sh
  docker rm -f pinned > /dev/null 2>&1
  true
hints:
  - "`docker image inspect -f '{{index .RepoDigests 0}}' nginx:1.31.8` prints `nginx@sha256:...`."
  - "`docker run -d --name pinned -p 127.0.0.1:8092:80 REFERENCE`, with the reference from the hint before."
checks:
  - name: pinned is running
    run: docker inspect -f '{{.State.Running}}' pinned 2>&1
    expect: "true"
  - name: It was started from nginx:1.31.8's digest
    run: |
      img=$(docker inspect -f '{{.Config.Image}}' pinned 2>/dev/null)
      want=$(docker image inspect -f '{{index .RepoDigests 0}}' nginx:1.31.8 2>/dev/null)
      case "$img" in
        *@"${want#*@}") echo "by digest" ;;
        *) echo "pinned runs '$img', not a reference ending in ${want#*@}" ;;
      esac
    expect: by digest
  - name: 127.0.0.1:8092 answers the welcome page
    run: curl -sS -m 5 http://127.0.0.1:8092/ 2>&1 | grep -o '<title>.*</title>' || echo "no welcome page on 127.0.0.1:8092"
    expect: "<title>Welcome to nginx!</title>"
    within: 30
solution: |
  d=$(docker image inspect -f '{{index .RepoDigests 0}}' nginx:1.31.8)
  docker run -d --name pinned -p 127.0.0.1:8092:80 "$d"
```
