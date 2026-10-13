---
id: compose-oci-artifacts
title: Publishing Compose apps to a registry
summary: "`docker compose publish` pushes a Compose project to a registry as an OCI artifact, and `docker compose -f oci://…` runs it from there. This lesson publishes to a local registry with TLS and a login, and reads what arrives: a manifest whose layers are the Compose files as written, an empty config, extends and env files under hashed names, and pinned image digests. It covers what publish refuses, the prompts it asks and the exit status of each answer; where a pulled project is cached and what it is named; the variable and remote-include prompts before `up` and `run`; a remote `extends` that runs a privileged container without any prompt; tags that move while digests stay; and the `--app` index that copies every image next to the project."
minutes: 45
objectives:
  - Publish a Compose project with `docker compose publish`, and read the manifest, config and layers it pushes
  - Predict which projects publish refuses, which ones it asks about, and what `-y`, `--with-env` and `--resolve-image-digests` change
  - Run a project from a registry with `-f oci://`, find its cache folder, and pin it to a digest
  - Know which remote content Compose asks about before `up` and `run`, and which it runs without asking
sources:
  - title: Package and deploy Docker Compose applications as OCI artifacts
    url: https://docs.docker.com/compose/how-tos/oci-artifact/
  - title: Trust model for Compose files
    url: https://docs.docker.com/compose/trust-model/
  - title: docker compose publish
    url: https://docs.docker.com/reference/cli/docker/compose/publish/
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/pkg/compose
    kind: tool
    note: "publish.go (the checks and prompts, the layers), internal/oci/push.go (the manifest and the OCI 1.0 fallback), pkg/remote/oci.go (the cache) and cmd/compose/options.go (the prompts before up). Quoted here from v5.5.1."
  - title: OCI artifacts on Docker Hub
    url: https://docs.docker.com/docker-hub/repos/manage/hub-images/oci-artifacts/
    kind: docs
    note: "How Docker Hub shows artifacts that are not images, such as a Compose project."
  - title: OCI image manifest specification
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md
    kind: reference
    note: "artifactType, the empty config descriptor, layers, data and subject, all used by publish."
---

A Compose file usually lives next to the source code, and whoever runs the application clones the repository first. `docker compose publish` gives the file a second home: it pushes the project to a registry, next to the images, and anyone who can pull from that registry runs it with `-f oci://…`. From the docs:

> Docker Compose supports working with OCI artifacts, allowing you to package and distribute your Compose applications through container registries. This means you can store your Compose files alongside your container images, making it easier to version, share, and deploy your multi-container applications.

Everything below was run with Compose v5.5.1, the version that appears in every layer's annotations.

```diagram compose-oci-artifact
publish turns each Compose file into a layer of one OCI manifest; -f oci:// pulls the manifest by digest into a cache folder and runs the project from there.
```

## A registry with TLS and a login

A plain `registry:3` on `localhost:5000` does not work here. `docker push` goes through the daemon, which allows plain HTTP to `localhost`. `docker compose publish` does not use the daemon for the artifact: it pushes with its own registry client, and that client always speaks HTTPS:

```console runnable
$ docker compose publish localhost:5000/lab/shop; echo "exit status $?"; crane ls localhost:5000/lab/shop
 web Skipped 
 worker Skipped 
 localhost:5000/lab/shop publishing 
 localhost:5000/lab/shop publishing 
failed to do request: Head "https://localhost:5000/v2/lab/shop/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": http: server gave HTTP response to HTTPS client
exit status 1
Error: reading tags for localhost:5000/lab/shop: GET http://localhost:5000/v2/lab/shop/tags/list?n=1000: NAME_UNKNOWN: repository name not known to registry; map[name:lab/shop]
```

`crane`, which does allow plain HTTP to localhost, confirms that nothing arrived.

So the lab runs `registry:3` on port 5443 with a certificate signed by its own CA, and a password:

```bash runnable
mkdir -p /home/learner/lab/cid/regtls && cd /home/learner/lab/cid/regtls
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA' 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=localhost' 2>/dev/null
printf 'subjectAltName=DNS:localhost\n' > san.ext
openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext 2>/dev/null
htpasswd -Bbn dev lab-pass-7 > htpasswd
docker run -d --name regtls -p 5443:5000 -v /home/learner/lab/cid/regtls:/certs:ro \
  -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key \
  -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/certs/htpasswd registry:3 >/dev/null
sudo mkdir -p /etc/docker/certs.d/localhost:5443 && sudo cp ca.crt /etc/docker/certs.d/localhost:5443/ca.crt
```

Line by line:

- `openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA'` makes the CA. `-x509` writes a self-signed certificate instead of a request, `-newkey rsa:2048` makes a new 2048-bit RSA key, and `-nodes` leaves that key unencrypted. The certificate is valid for 30 days and is named `Lab Registry CA`.
- The second `openssl req` has no `-x509`, so it writes a certificate signing request (`registry.csr`) for `CN=localhost` and the registry's own key, `registry.key`.
- `san.ext` holds the subjectAltName. TLS clients match the host name against this extension, not against the CN, so the certificate must name `localhost` here.
- `openssl x509 -req … -CA ca.crt -CAkey ca.key` signs the request with the CA. `-CAcreateserial` writes `ca.srl` for the serial number, and `-extfile san.ext` copies the extension into the certificate.
- `htpasswd -Bbn dev lab-pass-7` prints one `user:hash` line: `-B` hashes with bcrypt (the only format the registry accepts), `-b` takes the password from the command line, and `-n` prints instead of updating a file.
- The `REGISTRY_*` variables override the registry's config.yml: `REGISTRY_HTTP_TLS_*` turn on TLS with that certificate and key, and `REGISTRY_AUTH=htpasswd` with its `REALM` and `PATH` asks for the password. Inside the container the registry still listens on 5000; `-p 5443:5000` publishes it on 5443.
- `/etc/docker/certs.d/localhost:5443/ca.crt` makes the daemon trust the CA for that host, which `docker login` and `docker push` need. `/etc/docker` is root's, so `mkdir` and `cp` run with `sudo`.

The project to publish is in `~/lab/cid/pub/compose.yaml`: a web server and a worker, both on `busybox:1.37`, and a named volume:

```yaml
name: shop
services:
  web:
    image: busybox:1.37
    command: httpd -f -p 8080 -h /www
    ports:
      - "8080:8080"
    volumes:
      - pages:/www
  worker:
    image: busybox:1.37
    command: sleep infinity
volumes:
  pages:
```

## Publishing

`docker compose publish` takes one argument, the repository and an optional tag. It reads the project like any other Compose command, from `compose.yaml` in the current directory or from `-f`:

```console runnable
$ docker compose publish localhost:5443/lab/shop:1.0; echo "exit status $?"
 web Skipped 
 worker Skipped 
 localhost:5443/lab/shop:1.0 publishing 
 localhost:5443/lab/shop:1.0 publishing 
failed to do request: Head "https://localhost:5443/v2/lab/shop/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": tls: failed to verify certificate: x509: certificate signed by unknown authority
exit status 1
```

The CA is in `/etc/docker/certs.d/localhost:5443/`, but that folder belongs to the daemon, and Compose's client does not read it. It trusts the system's CA list, and Go programs on Linux read `SSL_CERT_FILE` as that list:

```console runnable
$ SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt docker compose publish localhost:5443/lab/shop:1.0; echo "exit status $?"
 worker Skipped 
 web Skipped 
 localhost:5443/lab/shop:1.0 publishing 
 localhost:5443/lab/shop:1.0 publishing 
push access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
exit status 1
```

`SSL_CERT_FILE` replaces the system bundle for that command, it does not add to it. A command that has it set trusts only the lab CA, so it would fail against Docker Hub; set it per command, or add the CA to the system store instead.

TLS works now, and the registry wants a password. Compose takes credentials from the same place as `docker push`: `docker login` and `~/.docker/config.json`:

```console runnable
$ echo lab-pass-7 | docker login localhost:5443 -u dev --password-stdin

WARNING! Your credentials are stored unencrypted in '/home/learner/.docker/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
$ SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt docker compose publish localhost:5443/lab/shop:1.0; echo "exit status $?"
 web Skipped 
 worker Skipped 
 localhost:5443/lab/shop:1.0 publishing 
 localhost:5443/lab/shop:1.0 published 
exit status 0
```

The output, line by line:

- ` web Skipped` and ` worker Skipped`: before the artifact, publish pushes the images the project builds (a service with both `build:` and `image:`). These services only name an image, so there is nothing to push. [Services that build](#services-that-build) shows the other case.
- `localhost:5443/lab/shop:1.0 publishing`: the files, the config and the manifest are being pushed. In the two failed runs above it appears twice: when a push fails, publish sends a second event with the same text and an error status, and the plain progress output prints only the text.
- `localhost:5443/lab/shop:1.0 published`: the manifest is in the registry under the tag.

The rest of this lesson sets `SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt` in the shell, so it no longer appears in the commands.

The options, from the help (from the help):

```console runnable
$ docker compose publish --help
Usage:  docker compose publish [OPTIONS] REPOSITORY[:TAG]

Publish compose application

Options:
      --app                     Published compose application (includes
                                referenced images)
      --dry-run                 Execute command in dry run mode
      --oci-version string      OCI image/artifact specification version
                                (automatically determined by default)
      --resolve-image-digests   Pin image tags to digests
      --with-env                Include environment variables in the
                                published OCI artifact
  -y, --yes                     Assume "yes" as answer to all prompts
```

Every option has its own section below. Without an argument, publish stops before reading anything:

```console runnable
$ docker compose publish; echo "exit status $?"
docker: 'docker compose publish' requires 1 argument

Usage:  docker compose publish [OPTIONS] REPOSITORY[:TAG]

Run 'docker compose publish --help' for more information
exit status 1
```

A name without a registry host goes to Docker Hub, like an image name: `shop:1.0` means `docker.io/library/shop:1.0`. `--dry-run` goes through every step without sending anything, so it is safe to try:

```console runnable
$ docker compose publish shop:1.0 --dry-run; echo "exit status $?"
 worker Skipped 
 web Skipped 
 shop:1.0 publishing 
 shop:1.0 published 
exit status 0
```

It says `published`, but nothing was pushed. The same run against the lab registry leaves no repository behind:

```console runnable
$ docker compose --dry-run publish -y localhost:5443/lab/dry:1; echo "exit status $?"; crane ls localhost:5443/lab/dry
 api Skipped 
 localhost:5443/lab/dry:1 publishing 
 localhost:5443/lab/dry:1 published 
exit status 0
Error: reading tags for localhost:5443/lab/dry: GET https://localhost:5443/v2/lab/dry/tags/list?n=1000: NAME_UNKNOWN: repository name not known to registry; map[name:lab/dry]
```

`--dry-run` is also a global Compose flag, so it works before or after `publish`.

## What the registry holds

`crane manifest` prints the manifest the tag points to:

```console runnable
$ crane manifest localhost:5443/lab/shop:1.0 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.compose.project",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.docker.compose.file+yaml",
      "digest": "sha256:662e983fea81d547c70239814988bdb3c572679dd1cf1c4cd23a1dff3af5138a",
      "size": 233,
      "annotations": {
        "com.docker.compose.file": "compose.yaml",
        "com.docker.compose.version": "5.5.1"
      },
      "data": "bmFtZTogc2hvcApzZXJ2aWNlczoKICB3ZWI6CiAgICBpbWFnZTogYnVzeWJveDoxLjM3CiAgICBjb21tYW5kOiBodHRwZCAtZiAtcCA4MDgwIC1oIC93d3cKICAgIHBvcnRzOgogICAgICAtICI4MDgwOjgwODAiCiAgICB2b2x1bWVzOgogICAgICAtIHBhZ2VzOi93d3cKICB3b3JrZXI6CiAgICBpbWFnZTogYnVzeWJveDoxLjM3CiAgICBjb21tYW5kOiBzbGVlcCBpbmZpbml0eQp2b2x1bWVzOgogIHBhZ2VzOgo="
    }
  ],
  "annotations": {
    "org.opencontainers.image.created": "2026-09-30T02:13:47Z"
  }
}
```

Field by field:

| Field | Value here | What it means |
| --- | --- | --- |
| `schemaVersion` | `2` | Always 2 for OCI and Docker v2 manifests. |
| `mediaType` | `application/vnd.oci.image.manifest.v1+json` | An ordinary OCI image manifest, so any registry that stores images stores this. |
| `artifactType` | `application/vnd.docker.compose.project` | Says this is a Compose project and not an image. `-f oci://` checks it. |
| `config.mediaType` | `application/vnd.oci.empty.v1+json` | The OCI "empty" descriptor: an artifact has no image config. |
| `config.digest`, `size` | `sha256:44136fa…`, `2` | The digest and size of the two bytes `{}`. Every empty config in every registry has this digest. |
| `config.data` | `e30=` | The same two bytes, `{}` in base64, inlined so a client does not have to fetch them. |
| `layers[].mediaType` | `application/vnd.docker.compose.file+yaml` | One Compose file. |
| `layers[].size` | `233` | The file's size in bytes. |
| `annotations."com.docker.compose.file"` | `compose.yaml` | The file's base name, for information: the consumer joins all Compose layers into one `compose.yaml`, and only uses this name for extends files. |
| `annotations."com.docker.compose.version"` | `5.5.1` | The Compose that published it. |
| `layers[].data` | base64 | The whole file again, inlined in the manifest. |
| `annotations."org.opencontainers.image.created"` | `2026-09-30T02:13:47Z` | When it was published, to the second. |

The layer is a blob like any image layer, and `crane blob` prints it:

```console runnable
$ crane blob localhost:5443/lab/shop@sha256:662e983fea81d547c70239814988bdb3c572679dd1cf1c4cd23a1dff3af5138a
name: shop
services:
  web:
    image: busybox:1.37
    command: httpd -f -p 8080 -h /www
    ports:
      - "8080:8080"
    volumes:
      - pages:/www
  worker:
    image: busybox:1.37
    command: sleep infinity
volumes:
  pages:
```

It is the file byte for byte, not the normalized form that `docker compose config` prints: `command` is still a string and `"8080:8080"` keeps its quotes. Variables stay as written too, and the consumer's Compose fills them in ([Variables](#variables) shows it). The config blob is the two bytes:

```console runnable
$ crane blob localhost:5443/lab/shop@sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a; echo
{}
$ crane digest localhost:5443/lab/shop:1.0
sha256:b5a97b2954d93a7f396130e8f30e459cb08dff8312e9fb517038d73b6b4982ee
```

The last line is the manifest's own digest, the one to pin later.

### OCI 1.0 and 1.1

`artifactType` only exists since version 1.1 of the OCI image specification. With `--oci-version 1.0`, publish marks the artifact the older way, with the config's media type:

```console runnable
$ docker compose publish --oci-version 1.0 localhost:5443/lab/shop:1.0-oci10; echo "exit status $?"
 web Skipped 
 worker Skipped 
 localhost:5443/lab/shop:1.0-oci10 publishing 
 localhost:5443/lab/shop:1.0-oci10 published 
exit status 0
$ crane manifest localhost:5443/lab/shop:1.0-oci10 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.docker.compose.config.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  …
}
```

There is no `artifactType`, and the config is still `{}` with the same digest, but its media type is Compose's own. The source explains the choice with the OCI spec's note (from the source):

> Implementers note: artifacts have historically been created without an artifactType field, and tooling to work with artifacts should fallback to the config.mediaType value.

Without the flag, the version is "automatically determined": publish pushes a 1.1 manifest, and if the registry answers with a 4xx error other than 401, 403 or 407, it pushes the 1.0 form instead. Only `1.0` and `1.1` exist. The version is checked only when the manifest is built, after the layers were uploaded, so a wrong value still leaves the file blobs in the registry, with no tag pointing at them:

```console runnable
$ docker compose publish --oci-version 2.0 localhost:5443/lab/shop:x; echo "exit status $?"
 worker Skipped 
 web Skipped 
 localhost:5443/lab/shop:x publishing 
 localhost:5443/lab/shop:x publishing 
unsupported OCI version: 2.0
exit status 1
```

### Tags and digests of a publish

Without a tag, publish uses `latest`, like `docker push`:

```console runnable
$ docker compose publish localhost:5443/lab/shop; echo "exit status $?"; crane ls localhost:5443/lab/shop
 worker Skipped 
 web Skipped 
 localhost:5443/lab/shop publishing 
 localhost:5443/lab/shop published 
exit status 0
1.0
1.0-oci10
1.0-pinned
latest
```

(`1.0-pinned` comes from a later section.) Publishing the same unchanged file to `1.0` again gives a new digest:

```console runnable
$ docker compose publish localhost:5443/lab/shop:1.0; echo "exit status $?"; crane digest localhost:5443/lab/shop:1.0
 worker Skipped 
 web Skipped 
 localhost:5443/lab/shop:1.0 publishing 
 localhost:5443/lab/shop:1.0 published 
exit status 0
sha256:026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684
```

The layer and the config are the same blobs as before, but the manifest carries `org.opencontainers.image.created`, and the time changed. So a digest identifies one publish, not one content: two people who publish the same files get two digests.

### The hidden flag for plain HTTP

The HTTP failure at the top has a way around it that the help does not show. `publish` has a hidden `--insecure-registry` flag:

```console runnable
$ docker compose publish --insecure-registry localhost:5000/lab/shop:1.0; echo "exit status $?"
 worker Skipped 
 web Skipped 
 localhost:5000/lab/shop:1.0 publishing 
 localhost:5000/lab/shop:1.0 published 
exit status 0
$ docker compose publish --help | grep -c insecure
0
```

The source says why it is hidden (from the source):

> Should **only** be used for testing purpose, we don't want to promote use of insecure registries

```quiz
id: publish-plain-registry
question: "`docker push localhost:5000/app:1` works against a plain-HTTP `registry:3`. `docker compose publish localhost:5000/lab/app:1` fails with `http: server gave HTTP response to HTTPS client`. Why?"
options:
  - text: "publish pushes the artifact with Compose's own registry client, which always uses HTTPS; only the daemon allows plain HTTP to localhost."
    correct: true
  - text: "The registry refuses artifacts that are not images."
    why: "The registry never answered a request: the client spoke TLS to a plain HTTP port."
  - text: "publish needs `docker login` first."
    why: "A missing login gives `no basic auth credentials`, and only after TLS has worked."
  - text: "The daemon's insecure-registries list must include localhost:5000."
    why: "The daemon is not involved in pushing the artifact, and it already treats localhost as insecure."
explain: "Use a registry with TLS, trusted through SSL_CERT_FILE or the system store. The hidden --insecure-registry flag is meant only for testing."
```

## What publish refuses and what it asks

A published file is read by people who did not write it, so publish checks the project first. The docs list three limitations (from the docs):

> There are limitations to publishing Compose applications as OCI artifacts. You can't publish a Compose configuration:
> - With service(s) containing bind mounts
> - With service(s) containing only a `build` section
> - That includes local files with the `include` attribute. To publish successfully, ensure that any included local files are also published. You can then use  `include` to reference these files as remote `include` is supported.

Compose 5.5.1 refuses two of them and only asks about the third. It runs these checks in this order, and stops at the first refusal or "no":

| Check | Result |
| --- | --- |
| a local `include` | refused |
| a service with `build:` and no `image:` | refused |
| a bind mount | a prompt |
| a secret the scanner recognises, in the Compose files, env files, or `configs` and `secrets` files | a prompt |
| an `env_file`, or a literal value for a key that looks sensitive | a prompt, unless `--with-env` |
| a literal inline `content:` in `configs` | a prompt |

Each example below runs in `~/lab/cid/pc` with a small `compose.yaml`.

### Refused: a local include

```yaml
include:
  - base.yaml
services:
  app:
    image: busybox:1.37
```

```console runnable
$ docker compose publish localhost:5443/lab/inc:1; echo "exit status $?"
cannot publish compose file with local includes
exit status 1
```

Only `compose.yaml` would be uploaded, and `base.yaml` would be missing on the other side. Publish `base.yaml` as its own artifact and include it with `oci://`, as [Remote includes](#remote-includes) does.

### Refused: a service that is only built

```yaml
services:
  app:
    build: .
  cache:
    image: busybox:1.37
```

```console runnable
$ docker compose publish localhost:5443/lab/build:1; echo "exit status $?"
your Compose stack cannot be published as it only contains a build section for service(s):
- "app"

exit status 1
```

The consumer has the Compose file but not the build context, so it could never build `app`. Give the service an `image:` in a registry the consumer can pull from; publish then pushes that image too.

### Asked: bind mounts

```yaml
services:
  web:
    image: busybox:1.37
    volumes:
      - ./site:/www
      - /var/run/docker.sock:/var/run/docker.sock
```

```console runnable
$ docker compose publish localhost:5443/lab/bind:1 < /dev/null; echo "exit status $?"
you are about to publish bind mounts declaration within your OCI artifact.
only the bind mount declarations will be added to the OCI artifact (not content)
please double check that you are not mounting potential user's sensitive directories or data
web/home/learner/lab/cid/pc/site:/www:rw
/var/run/docker.sock:/var/run/docker.sock:rw
Are you ok to publish these bind mount declarations?
exit status 130
```

What the prompt says:

- Only the declaration is published, not the files in `./site`.
- Then one line per service with its bind mounts. The code writes the service name and the first mount with nothing between them, so `web` and `~/lab/cid/pc/site:/www:rw` run together as `web/home/learner/lab/cid/pc/site:/www:rw`. The mounts are printed resolved: `./site` became the absolute path, and `:rw` was added.
- The question has no `[y/N]`, but the default is no.

With `< /dev/null` there is nothing to answer, which counts as no, and publish exits with **130**, the status Compose uses for a cancelled command. `-y` answers yes:

```console runnable
$ docker compose publish -y localhost:5443/lab/bind:1; echo "exit status $?"
 web Skipped 
 localhost:5443/lab/bind:1 publishing 
 localhost:5443/lab/bind:1 published 
exit status 0
$ crane blob localhost:5443/lab/bind@sha256:a80505c3c7d5e02f88fa3deea543b21302a33f95e4193463b5afc638af6425ea
services:
  web:
    image: busybox:1.37
    volumes:
      - ./site:/www
      - /var/run/docker.sock:/var/run/docker.sock
```

The file keeps the relative `./site`. On the consumer's side, relative paths resolve against the folder the artifact is cached in, while absolute paths stay absolute:

```console runnable
$ docker compose -f oci://localhost:5443/lab/bind:1 config --format json < /dev/null | jq -c '.services.web.volumes[] | {type, source, target}'
{"type":"bind","source":"/home/learner/.cache/docker-compose/9f7006798ca5bab3337ea121241076db96d85a5b9d369868ed436808c75c7071/site","target":"/www"}
{"type":"bind","source":"/var/run/docker.sock","target":"/var/run/docker.sock"}
```

So `./site` mounts an empty folder in the cache, and `/var/run/docker.sock` mounts the consumer's own Docker socket, which gives the container control of their daemon.

### Asked: secrets the scanner finds

Publish scans the Compose files, every `env_file`, and every file named by `configs` and `secrets`, with the DefangLabs secret-detector library. A file with a private key:

```yaml
services:
  app:
    image: busybox:1.37
    secrets:
      - signing
secrets:
  signing:
    file: ./key.pem
```

```console runnable
$ docker compose publish localhost:5443/lab/sec:1 < /dev/null; echo "exit status $?"
you are about to publish sensitive data within your OCI artifact.
please double check that you are not leaking sensitive data
Private Key
"": -----BEGIN DSA PRIVATE KEY-----
xxxxx
-----END DSA PRIVATE KEY-----
Are you ok to publish these sensitive data?
exit status 130
```

Each finding is two lines: the detector's name for it (`Private Key`), then the key it was found under and the value. A match inside a file has no key, hence `""`. The docs' example shows more detectors, among them `AWS Client ID`, `AWS Secret Key`, `Github authentication` and `JSON Web Token`.

The prompt is about what the scanner saw, not about what is uploaded. Publish never uploads `configs` and `secrets` files: the published file names `./key.pem`, and the consumer needs their own.

### Asked: environment values

```yaml
services:
  api:
    image: busybox:1.37
    environment:
      LOG_LEVEL: debug
      DB_PASSWORD: s3cret-value
      API_TOKEN: ${API_TOKEN}
```

```console runnable
$ docker compose publish localhost:5443/lab/env:1; echo "exit status $?"
time="2026-09-30T02:14:36Z" level=warning msg="The \"API_TOKEN\" variable is not set. Defaulting to a blank string."
you are about to publish env-related declarations within your OCI artifact.
env_file paths and literal values for sensitive-looking keys are embedded as-is in the published YAML;
interpolated values like "${VAR}" are kept symbolic and have already been excluded.
  service "api": literal value for "DB_PASSWORD"
Use --with-env to silence this prompt and always publish env declarations.
Are you ok to publish these env declarations?
exit status 130
```

Line by line:

- The `level=warning` line comes from loading the project, as any Compose command does. Publish needs the resolved project for its checks, so unset variables warn here even though the file is uploaded with `${API_TOKEN}` as written.
- `env_file paths and literal values for sensitive-looking keys are embedded as-is`: the two things this check looks for.
- `interpolated values like "${VAR}" are kept symbolic`: `API_TOKEN: ${API_TOKEN}` is not reported. Its value comes from the consumer's environment, not from the file.
- `service "api": literal value for "DB_PASSWORD"`: the key looks sensitive (the detector matches words such as `password`) and its value is written in the file. `LOG_LEVEL: debug` is literal too, but its key does not look sensitive.

The docs' example of this prompt is older: it says `you are about to publish environment variables within your OCI artifact.` and lists every variable of every service.

The answers:

```console runnable
$ echo n | docker compose publish localhost:5443/lab/env:1; echo "exit status $?"
…
Are you ok to publish these env declarations?
exit status 130
$ echo y | docker compose publish localhost:5443/lab/env:1; echo "exit status $?"
…
Are you ok to publish these env declarations? api Skipped 
time="2026-09-30T02:14:36Z" level=warning msg="The \"API_TOKEN\" variable is not set. Defaulting to a blank string."
 localhost:5443/lab/env:1 publishing 
 localhost:5443/lab/env:1 published 
exit status 0
```

`echo y` answers the one line the prompt reads. `-y` answers every prompt, and `--with-env` turns off this one:

```console runnable
$ docker compose publish -y localhost:5443/lab/env:2; echo "exit status $?"
time="2026-09-30T02:14:36Z" level=warning msg="The \"API_TOKEN\" variable is not set. Defaulting to a blank string."
 api Skipped 
time="2026-09-30T02:14:36Z" level=warning msg="The \"API_TOKEN\" variable is not set. Defaulting to a blank string."
 localhost:5443/lab/env:2 publishing 
 localhost:5443/lab/env:2 published 
exit status 0
$ docker compose publish --with-env localhost:5443/lab/env:3; echo "exit status $?"
…
 localhost:5443/lab/env:3 published 
exit status 0
```

The docs say (from the docs): "If you decline, the publish process stops without sending anything to the registry." That holds, because every check runs before the first push:

```console runnable
$ docker compose publish localhost:5443/lab/declined:1 < /dev/null; echo "exit status $?"; crane ls localhost:5443/lab/declined
you are about to publish env-related declarations within your OCI artifact.
…
exit status 130
Error: reading tags for localhost:5443/lab/declined: GET https://localhost:5443/v2/lab/declined/tags/list?n=1000: NAME_UNKNOWN: repository name not known to registry; map[name:lab/declined]
```

To publish without a prompt and without the secret, make the value a variable: `DB_PASSWORD: ${DB_PASSWORD}`. Each consumer then sets their own.

### Asked: inline config content

```yaml
services:
  app:
    image: busybox:1.37
    configs:
      - settings
configs:
  settings:
    content: |
      mode=production
```

```console runnable
$ docker compose publish localhost:5443/lab/cfg:1 < /dev/null; echo "exit status $?"
you are about to publish literal inline config content within your OCI artifact.
  config "settings"
Are you ok to publish these config contents?
exit status 130
```

Any `content:` with a literal part is reported, whatever it contains, because it is published as written. A value that is only a variable is not:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    configs:
      - settings
configs:
  settings:
    content: ${SETTINGS}
$ SETTINGS=x docker compose publish --dry-run localhost:5443/lab/cfg:2 < /dev/null; echo "exit status $?"
 app Skipped 
 localhost:5443/lab/cfg:2 publishing 
 localhost:5443/lab/cfg:2 published 
exit status 0
```

`--with-env` does not turn this prompt off. The source keeps the two apart because the flag is documented for environment variables only. `-y` does:

```console runnable
$ docker compose publish --with-env --dry-run localhost:5443/lab/cfg:3 < /dev/null; echo "exit status $?"
you are about to publish literal inline config content within your OCI artifact.
  config "settings"
Are you ok to publish these config contents?
exit status 130
$ docker compose publish -y --dry-run localhost:5443/lab/cfg:3 < /dev/null; echo "exit status $?"
 app Skipped 
 localhost:5443/lab/cfg:3 publishing 
 localhost:5443/lab/cfg:3 published 
exit status 0
```

### Profiles

Publish reads the project with every profile turned on, so services behind `profiles:` are published too:

```yaml
services:
  app:
    image: busybox:1.37
  debug:
    image: busybox:1.37
    profiles: [debug]
```

```console runnable
$ docker compose publish --dry-run localhost:5443/lab/prof:1; echo "exit status $?"
 app Skipped 
 debug Skipped 
 localhost:5443/lab/prof:1 publishing 
 localhost:5443/lab/prof:1 published 
exit status 0
```

`debug` goes through the same checks as the other services. The file is uploaded whole anyway, so the consumer gets the profile and chooses with `--profile`.

```quiz
id: publish-exit-130
question: "A CI job runs `docker compose publish registry.example.com/team/app:1.4` and fails with exit status 130, after printing `Are you ok to publish these env declarations?`. What happened, and what got pushed?"
options:
  - text: "A prompt got no answer, which counts as no. Nothing was pushed."
    correct: true
  - text: "The registry refused the push; the manifest may be half uploaded."
    why: "Every check and prompt runs before the first push, and a registry error exits with 1."
  - text: "The job was killed by SIGINT after the artifact was pushed."
    why: "130 is Compose's status for a cancelled command, here a prompt answered no."
  - text: "The env values were published, but the tag was not moved."
    why: "Declining stops publish before anything is sent."
explain: "In CI, remove the literal values (use ${VAR}), or pass --with-env, or -y once you have checked what the prompts would report."
```

## Env files and --with-env

An `env_file` path points into the publisher's disk, which the consumer does not have. Publish rewrites it:

```yaml
services:
  api:
    image: busybox:1.37
    env_file: app.env
```

`app.env` holds `GREETING=hello` and `DB_PASSWORD=from-file-9`.

```console runnable
$ docker compose publish -y localhost:5443/lab/envfile:1; echo "exit status $?"
 api Skipped 
 localhost:5443/lab/envfile:1 publishing 
 localhost:5443/lab/envfile:1 published 
exit status 0
$ layers localhost:5443/lab/envfile:1
{"mediaType":"application/vnd.docker.compose.file+yaml","size":124,"annotations":{"com.docker.compose.file":"compose.yaml","com.docker.compose.version":"5.5.1"}}
$ crane blob localhost:5443/lab/envfile@sha256:9c86a44dbb8793e72e6d5528a3640a8d4348f10a6b7883f41b69d22f5fe93790
services:
  api:
    image: busybox:1.37
    env_file: 7940e8dbdaf49f19cdf86ba252e1e7b17c329dd05cd54be31c7a6016107f8eaf.env
```

(`layers` is a small shell function: `crane manifest "$1" | jq -c '.layers[] | {mediaType, size, annotations}'`.)

The new name is the SHA-256 of the file's absolute path, so the path itself is not published. The second line is for `common.yaml`, used in the next section:

```console runnable
$ printf '/home/learner/lab/cid/pc/app.env' | sha256sum; printf '/home/learner/lab/cid/pc/common.yaml' | sha256sum
7940e8dbdaf49f19cdf86ba252e1e7b17c329dd05cd54be31c7a6016107f8eaf  -
a79fd77c7d9eae2b48cf2b48b58b6a214a0201897516f964bfb1cfa0865f5997  -
```

Only the reference was rewritten; the file was not uploaded, and the manifest has one layer. With `--with-env` it is:

```console runnable
$ docker compose publish --with-env -y localhost:5443/lab/envfile:2; echo "exit status $?"
 api Skipped 
 localhost:5443/lab/envfile:2 publishing 
 localhost:5443/lab/envfile:2 published 
exit status 0
$ layers localhost:5443/lab/envfile:2
{"mediaType":"application/vnd.docker.compose.file+yaml","size":124,"annotations":{"com.docker.compose.file":"compose.yaml","com.docker.compose.version":"5.5.1"}}
{"mediaType":"application/vnd.docker.compose.envfile","size":39,"annotations":{"com.docker.compose.envfile":"7940e8dbdaf49f19cdf86ba252e1e7b17c329dd05cd54be31c7a6016107f8eaf.env","com.docker.compose.version":"5.5.1"}}
$ crane blob localhost:5443/lab/envfile@sha256:e8e3bea4c6ddfb1db55d6755840d9aa6b5467e195a58ba78e38f002764cf5e1e
GREETING=hello
DB_PASSWORD=from-file-9
```

The second layer has its own media type, `application/vnd.docker.compose.envfile`, and its annotation `com.docker.compose.envfile` gives the name the consumer writes it under. It holds the whole file, secrets included. What each tag does for the consumer is in [Running a project from a registry](#running-a-project-from-a-registry).

## Several files, extends and pinned images

A project made of several `-f` files is published as one layer per file, in order. A service that `extends` a service in a local file gets that file as another layer. Here `compose.yaml` extends `common.yaml`:

```yaml
services:
  app:
    extends:
      file: common.yaml
      service: common
```

`common.yaml` defines `common` with `image: busybox:1.37` and `command: sleep infinity`, and `compose.prod.yaml` adds a label:

```yaml
services:
  app:
    labels:
      tier: prod
```

```console runnable
$ docker compose -f compose.yaml -f compose.prod.yaml publish --resolve-image-digests localhost:5443/lab/ext:1; echo "exit status $?"
 app Skipped 
 localhost:5443/lab/ext:1 publishing 
 localhost:5443/lab/ext:1 published 
exit status 0
$ layers localhost:5443/lab/ext:1
{"mediaType":"application/vnd.docker.compose.file+yaml","size":134,"annotations":{"com.docker.compose.file":"compose.yaml","com.docker.compose.version":"5.5.1"}}
{"mediaType":"application/vnd.docker.compose.file+yaml","size":46,"annotations":{"com.docker.compose.file":"compose.prod.yaml","com.docker.compose.version":"5.5.1"}}
{"mediaType":"application/vnd.docker.compose.file+yaml","size":72,"annotations":{"com.docker.compose.extends":"true","com.docker.compose.file":"a79fd77c7d9eae2b48cf2b48b58b6a214a0201897516f964bfb1cfa0865f5997.yaml","com.docker.compose.version":"5.5.1"}}
{"mediaType":"application/vnd.docker.compose.file+yaml","size":131,"annotations":{"com.docker.compose.file":"image-digests.yaml","com.docker.compose.version":"5.5.1"}}
```

Four layers, in this order:

1. `compose.yaml`, the first `-f` file, with its `extends.file` rewritten:

   ```console runnable
   $ crane blob localhost:5443/lab/ext@sha256:81ad23171d3b0719d272286eddc8886c7aba6f1a70470a6467ae438e42be691a
   services:
     app:
       extends:
         file: a79fd77c7d9eae2b48cf2b48b58b6a214a0201897516f964bfb1cfa0865f5997.yaml
         service: common
   ```

2. `compose.prod.yaml`, the second `-f` file, as written:

   ```console runnable
   $ crane blob localhost:5443/lab/ext@sha256:551649dc04386095dbcc9470ba123e1e5b7ac79b0f33bd6e33362102677aa58f
   services:
     app:
       labels:
         tier: prod
   ```

3. `common.yaml` under the SHA-256 of its path (`a79fd77c…`, as computed above), with the annotation `com.docker.compose.extends: "true"`:

   ```console runnable
   $ crane blob localhost:5443/lab/ext@sha256:7d178a9fe8026087c8e16420a7eba95e2c91ad74d36af264e3c1573f1e76c520
   services:
     common:
       image: busybox:1.37
       command: sleep infinity
   ```

4. `image-digests.yaml`, which `--resolve-image-digests` adds. It is an override file that Compose writes: every service's image, with the registry spelled out and the digest the tag had at publish time:

   ```console runnable
   $ crane blob localhost:5443/lab/ext@sha256:25053691749332be5981d4ad8776dbe70862a91e247e1e1cb62cd7ded61b3afe
   services:
     app:
       image: docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
   ```

`--resolve-image-digests` does not change the Compose files: `shop:1.0-pinned`, published with it, has the same `compose.yaml` layer (`sha256:662e983f…`) as `shop:1.0`, plus an `image-digests.yaml`. The digest is the tag's image index, so it pins every platform at once. Without the flag, `busybox:1.37` is whatever that tag points to on the day each consumer pulls it.

An `extends` whose `file:` is itself `oci://…` is not a local file, so it is left as written and nothing is added; [Remote extends](#remote-extends) shows what that means for the consumer.

```quiz
id: publish-envfile
question: "compose.yaml has `env_file: app.env` and you publish it with `docker compose publish -y registry.example.com/team/app:1`. A colleague runs `docker compose -f oci://registry.example.com/team/app:1 up`. What happens?"
options:
  - text: "It fails: the published file names `<sha256>.env`, and that file was not uploaded."
    correct: true
  - text: "It works: publish uploads env files with the Compose file."
    why: "Only --with-env adds the env file as a layer."
  - text: "It works, with app.env read from the colleague's current directory."
    why: "The reference was rewritten to a hashed name, which resolves in the cache folder."
  - text: "It works, with the variables left empty."
    why: "A missing env_file is an error unless it is marked `required: false`."
explain: "Publish with --with-env to upload the file (secrets included), or use environment: with ${VAR} values that each consumer sets."
```

## Running a project from a registry

`-f oci://` followed by a reference loads a published project instead of a local file. From the docs:

> The `oci://` prefix indicates that the Compose file should be pulled from an OCI-compliant registry rather than loaded from the local filesystem.

These commands run in an empty folder, `~/lab/cid/run`, with a fresh cache. `config` shows what Compose will apply, without starting anything:

```console runnable
$ docker compose -f oci://localhost:5443/lab/shop:1.0 config < /dev/null; echo "exit status $?"
name: shop
services:
  web:
    command:
      - httpd
      - -f
      - -p
      - "8080"
      - -h
      - /www
    image: busybox:1.37
    networks:
      default: null
    ports:
      - mode: ingress
        target: 8080
        published: "8080"
        protocol: tcp
    volumes:
      - type: volume
        source: pages
        target: /www
        volume: {}
  worker:
    command:
      - sleep
      - infinity
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: shop_default
volumes:
  pages:
    name: shop_pages
exit status 0
```

The artifact is downloaded into a cache folder first, and Compose loads it from there:

```console runnable
$ find ~/.cache/docker-compose
/home/learner/.cache/docker-compose
/home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684
/home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684/compose.yaml
```

- The folder is `docker-compose` in the user's cache folder: `$XDG_CACHE_HOME` if it is set, `~/.cache` otherwise on Linux, and `~/Library/Caches` on macOS, as in the docs' example.
- The subfolder is named after the manifest's digest. `026f22a8…` is the digest `shop:1.0` had at that moment (the republish in [Tags and digests of a publish](#tags-and-digests-of-a-publish)).
- The Compose layers are written into that one `compose.yaml`; extends files and env files are written next to it under their hashed names.

With `XDG_CACHE_HOME` set, the same project lands elsewhere:

```console runnable
$ XDG_CACHE_HOME=/home/learner/lab/cid/xdg docker compose -f oci://localhost:5443/lab/shop:1.0 config --services < /dev/null; find /home/learner/lab/cid/xdg -name compose.yaml
worker
web
/home/learner/lab/cid/xdg/docker-compose/2e4f285f3ec24a52c31c45a4a48aa5735be867949573406653bd7764f995f4a4/compose.yaml
```

(`shop:1.0` had been republished by then, so the digest is different.)

`up` works the same way, and says where the project is stored:

```console runnable
$ docker compose -f oci://localhost:5443/lab/shop:1.0 up -d; echo "exit status $?"
Your compose stack "oci://localhost:5443/lab/shop:1.0" is stored in "/home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684"
 Image busybox:1.37 Pulling 
…
 Image busybox:1.37 Pulled 
 Network shop_default Creating 
 Volume shop_pages Creating 
…
 Container shop-web-1 Started 
 Container shop-worker-1 Started 
exit status 0
$ docker compose -f oci://localhost:5443/lab/shop:1.0 ps --format 'table {{.Name}}\t{{.Status}}\t{{.Ports}}'
NAME            STATUS                  PORTS
shop-web-1      Up Less than a second   0.0.0.0:8080->8080/tcp, [::]:8080->8080/tcp
shop-worker-1   Up Less than a second   
$ docker compose ls
NAME                STATUS              CONFIG FILES
shop                running(2)          /home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684/compose.yaml
```

To Compose, the project is the file in the cache. The containers' labels say so too:

```console runnable
$ docker inspect shop-web-1 --format '{{index .Config.Labels "com.docker.compose.project.config_files"}} {{index .Config.Labels "com.docker.compose.project.working_dir"}}'
/home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684/compose.yaml /home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684
```

The working directory is the cache folder, which is why a relative bind mount such as `./site` resolves there. Every command needs the same `-f oci://…`, or `-p` with the project name:

```console runnable
$ docker compose -p shop ps -q | wc -l; docker compose -f oci://localhost:5443/lab/shop:1.0 down -v; echo "exit status $?"
2
 Container shop-worker-1 Stopping 
 Container shop-web-1 Stopping 
…
 Volume shop_pages Removed 
 Network shop_default Removed 
exit status 0
```

`down` leaves the cache folder in place; the listing in [Tags move, digests stay](#tags-move-digests-stay) still has it. Remove `~/.cache/docker-compose` yourself when it grows.

The project name comes from the usual places: `-p`, `COMPOSE_PROJECT_NAME`, the file's `name:` (here `shop`), and last, the current folder. A published file without `name:` is named after the folder you run it from, `run` below, not after the repository.

### Variables

Variables are published as written, and filled in by the consumer. This file has a default, a required variable and a plain one:

```yaml
services:
  app:
    image: busybox:${TAG:-1.37}
    command: sh -c 'echo $$GREETING; sleep infinity'
    environment:
      GREETING: ${GREETING:?set GREETING}
      REGION: ${REGION}
```

```console runnable
$ GREETING=hi docker compose publish localhost:5443/lab/vars:1; echo "exit status $?"
time="2026-09-30T02:15:54Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
 app Skipped 
time="2026-09-30T02:15:54Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
 localhost:5443/lab/vars:1 publishing 
 localhost:5443/lab/vars:1 published 
exit status 0
$ crane blob localhost:5443/lab/vars@sha256:3278122d177a2b2649d7486677bf279305588941d831df6a445d89a6e7fc22f9
services:
  app:
    image: busybox:${TAG:-1.37}
    command: sh -c 'echo $$GREETING; sleep infinity'
    environment:
      GREETING: ${GREETING:?set GREETING}
      REGION: ${REGION}
```

`GREETING=hi` was needed only because loading the project requires it; `hi` is not in the artifact. The consumer has to set it:

```console runnable
$ docker compose -f oci://localhost:5443/lab/vars:1 config < /dev/null; echo "exit status $?"
time="2026-09-30T02:15:54Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
error while interpolating services.app.environment.GREETING: required variable GREETING is missing a value: set GREETING
exit status 1
$ GREETING=hello docker compose -f oci://localhost:5443/lab/vars:1 config < /dev/null; echo "exit status $?"
time="2026-09-30T02:15:54Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
name: run
services:
  app:
    command:
      - sh
      - -c
      - echo $$GREETING; sleep infinity
    environment:
      GREETING: hello
      REGION: ""
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: run_default
exit status 0
```

The file has no `name:`, so the project is `run`, after the folder. A `.env` file is read from the current folder as usual, not from the artifact. With `GREETING=from-dotenv` in `~/lab/cid/run/.env`:

```console runnable
$ docker compose -f oci://localhost:5443/lab/vars:1 config --format json < /dev/null | jq -c '.services.app.environment'
time="2026-09-30T02:30:50Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
{"GREETING":"from-dotenv","REGION":""}
```

### Env files, extends and several files on the consumer's side

`envfile:1` was published without `--with-env`, so its rewritten `env_file` points at a file that is not there:

```console runnable
$ docker compose -f oci://localhost:5443/lab/envfile:1 config < /dev/null; echo "exit status $?"
env file /home/learner/.cache/docker-compose/f969a7bc3d10aad9a007f3e919b433c1795f369a66e7fa3b020d7be23bf7c1ac/7940e8dbdaf49f19cdf86ba252e1e7b17c329dd05cd54be31c7a6016107f8eaf.env not found: stat /home/learner/.cache/docker-compose/f969a7bc3d10aad9a007f3e919b433c1795f369a66e7fa3b020d7be23bf7c1ac/7940e8dbdaf49f19cdf86ba252e1e7b17c329dd05cd54be31c7a6016107f8eaf.env: no such file or directory
exit status 1
$ docker compose -f oci://localhost:5443/lab/envfile:2 config < /dev/null; echo "exit status $?"
name: run
services:
  api:
    environment:
      DB_PASSWORD: from-file-9
      GREETING: hello
    image: busybox:1.37
    networks:
      default: null
networks:
  default:
    name: run_default
exit status 0
```

`envfile:2` had the env file as a layer, and it was written next to `compose.yaml`:

```console runnable
$ ls ~/.cache/docker-compose/*/
/home/learner/.cache/docker-compose/026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684/:
compose.yaml

/home/learner/.cache/docker-compose/8d95cff3c9a71b30702db95ad6728a89951a89fc85ca837aa2e82e87498aa322/:
7940e8dbdaf49f19cdf86ba252e1e7b17c329dd05cd54be31c7a6016107f8eaf.env
compose.yaml

/home/learner/.cache/docker-compose/e010919dcff513681c762f4eb47a4bf2152859ef2d8be2d31d6c21d54eb4cd2b/:
compose.yaml

/home/learner/.cache/docker-compose/f969a7bc3d10aad9a007f3e919b433c1795f369a66e7fa3b020d7be23bf7c1ac/:
compose.yaml
```

`ext:1`, with its four layers, loads as one project with the label from the second file and the pinned image:

```console runnable
$ docker compose -f oci://localhost:5443/lab/ext:1 config < /dev/null; echo "exit status $?"
name: run
services:
  app:
    command:
      - sleep
      - infinity
    image: docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
    labels:
      tier: prod
    networks:
      default: null
networks:
  default:
    name: run_default
exit status 0
```

In the cache, the Compose layers are joined into one `compose.yaml`, one YAML document each, separated by `---`, in the manifest's order; the extends file sits next to it under its hashed name:

```console runnable
$ cat ~/.cache/docker-compose/7fae2358c25e5e5306878bd9f3d094c968c52959cd6b6db84fadeb7f40a4e9b7/compose.yaml
services:
  app:
    extends:
      file: a79fd77c7d9eae2b48cf2b48b58b6a214a0201897516f964bfb1cfa0865f5997.yaml
      service: common

---
services:
  app:
    labels:
      tier: prod

---
services:
  app:
    image: docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
$ ls ~/.cache/docker-compose/7fae2358c25e5e5306878bd9f3d094c968c52959cd6b6db84fadeb7f40a4e9b7/
a79fd77c7d9eae2b48cf2b48b58b6a214a0201897516f964bfb1cfa0865f5997.yaml
compose.yaml
```

Compose merges the documents of one file in order, as it merges `-f` files, so `image-digests.yaml`, the last document, overrides the image.

### When it does not load

A registry reference is an experimental source that a variable can turn off:

```console runnable
$ COMPOSE_EXPERIMENTAL_OCI_REMOTE=false docker compose -f oci://localhost:5443/lab/shop:1.0 config; echo "exit status $?"
OCI remote resource is disabled by "COMPOSE_EXPERIMENTAL_OCI_REMOTE"
exit status 1
```

`COMPOSE_EXPERIMENTAL_GIT_REMOTE=false` does the same for Git URLs in `-f` and `include`. A manifest without Compose's artifact type is refused. Here `busybox:1.37` was copied into the lab registry with `crane copy`:

```console runnable
$ docker compose -f oci://localhost:5443/lab/busybox:1.37 config; echo "exit status $?"
localhost:5443/lab/busybox:1.37 is not a compose project OCI artifact, but 
exit status 1
```

The message ends after `but`: it meant to name the type it found, and an image manifest has no `artifactType` to print.

Pulling uses the same client as publishing, so a plain-HTTP registry fails the same way. The global `--insecure-registry` flag, hidden like publish's, takes a host:

```console runnable
$ docker compose -f oci://localhost:5000/lab/shop:1.0 config --services; echo "exit status $?"
time="2026-09-30T02:16:11Z" level=info msg="fetch failed" error="failed to do request: Head \"https://localhost:5000/v2/lab/shop/manifests/1.0\": http: server gave HTTP response to HTTPS client" host="localhost:5000" method=HEAD spanID=e572ad7ddb203bd2 traceID=7482d1fd217fdc31aecd2c16ae517ff0 url="https://localhost:5000/v2/lab/shop/manifests/1.0"
failed to pull OCI resource "localhost:5000/lab/shop:1.0": failed to do request: Head "https://localhost:5000/v2/lab/shop/manifests/1.0": http: server gave HTTP response to HTTPS client
exit status 1
$ docker compose --insecure-registry localhost:5000 -f oci://localhost:5000/lab/shop:1.0 config --services; echo "exit status $?"
web
worker
exit status 0
```

Its help text, from the source, is "Use insecure registry to pull Compose OCI artifacts. Doesn't apply to images".

```quiz
id: oci-cache-folder
question: "You ran `docker compose -f oci://registry.example.com/team/app:2 up -d` from `/home/dev`. Where is the Compose file that `docker compose ls` lists for the project?"
options:
  - text: "In `~/.cache/docker-compose/<manifest digest>/compose.yaml`."
    correct: true
  - text: "In `/home/dev/compose.yaml`, written when the project was pulled."
    why: "Nothing is written to the current folder; the file goes to the cache."
  - text: "Nowhere: the file is kept in memory for the length of the command."
    why: "It is written to disk, and the containers' config_files label points at it."
  - text: "In `~/.cache/docker-compose/app/2/compose.yaml`."
    why: "The folder is named after the manifest digest, not the name and tag."
explain: "On macOS the cache is ~/Library/Caches/docker-compose, and XDG_CACHE_HOME moves it on Linux. The project's working directory is that folder too."
```

## Prompts before up and run

The docs warn that running a remote project can ask questions (from the docs):

> When you run an application from an OCI artifact, Compose may display warning messages that require you to confirm the following so as to limit the risk of running a malicious application:
>
> - A list of the interpolation variables used along with their values
> - A list of all environment variables used by the application
> - If your OCI artifact application is using another remote resources, for example via [`include`](/reference/compose-file/include/).

The source has two of these, the variables and the remote includes. Both run only for `up` and `run`, and only when the **first** `-f` is remote. `config` above asked nothing.

### The variables

```console runnable
$ GREETING=hello docker compose -f oci://localhost:5443/lab/vars:1 up -d < /dev/null; echo "exit status $?"
time="2026-09-30T02:16:57Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
Your compose stack "oci://localhost:5443/lab/vars:1" is stored in "/home/learner/.cache/docker-compose/e010919dcff513681c762f4eb47a4bf2152859ef2d8be2d31d6c21d54eb4cd2b"

Found the following variables in configuration:
VARIABLE   VALUE     SOURCE         REQUIRED   DEFAULT
GREETING   hello     environment    yes        
REGION     <unset>   none           no         
TAG        1.37      compose file   no         1.37

Do you want to proceed with these variables? [Y/n]: operation cancelled by user
exit status 1
```

The table has one row per variable in the file, sorted by name:

| Column | Meaning |
| --- | --- |
| `VARIABLE` | The name, as written in `${…}`. |
| `VALUE` | The value it will get, or `<unset>`. |
| `SOURCE` | Where the value came from, first match wins: `command-line`, `environment` (the shell), `compose file` (the `:-` default), or `none`. |
| `REQUIRED` | `yes` for `${VAR:?message}` and `${VAR?message}`. |
| `DEFAULT` | The default written in the file. |

The docs' example differs from 5.5.1 in two ways. It shows `REGISTRY=myregistry.com docker compose …` as `command-line`, but a variable set in front of the command is in the environment, as `GREETING=hello` shows; the source has a `command-line` source, but `up` passes it no values, and `run -e GREETING=cli` still showed `environment`. And its `default` source is called `compose file`.

The table only looks at the shell's environment, not at `.env`. With `GREETING=from-dotenv` in `.env` and nothing in the shell, the project gets `from-dotenv`, as `config` showed above, but the table says it is unset:

```console runnable
$ docker compose -f oci://localhost:5443/lab/vars:1 up -d < /dev/null; echo "exit status $?"
…
Found the following variables in configuration:
VARIABLE   VALUE     SOURCE         REQUIRED   DEFAULT
GREETING   <unset>   none           yes        
REGION     <unset>   none           no         
TAG        1.37      compose file   no         1.37

Do you want to proceed with these variables? [Y/n]: operation cancelled by user
exit status 1
```

The prompt says `[Y/n]`, and yes is the default at a terminal, but with no input at all it reads as no: `operation cancelled by user`, exit status **1**, not 130. An answer lets it through. With `TAG=1.37` in the environment, TAG's source changes:

```console runnable
$ echo y | GREETING=hello TAG=1.37 docker compose -f oci://localhost:5443/lab/vars:1 up -d; echo "exit status $?"
time="2026-09-30T02:16:58Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
Your compose stack "oci://localhost:5443/lab/vars:1" is stored in "/home/learner/.cache/docker-compose/e010919dcff513681c762f4eb47a4bf2152859ef2d8be2d31d6c21d54eb4cd2b"

Found the following variables in configuration:
VARIABLE   VALUE     SOURCE        REQUIRED   DEFAULT
GREETING   hello     environment   yes        
REGION     <unset>   none          no         
TAG        1.37      environment   no         1.37

Do you want to proceed with these variables? [Y/n]:  Network run_default Creating 
…
 Container run-app-1 Started 
exit status 0
```

`-y` (`--yes`) on `up` skips every prompt:

```console runnable
$ GREETING=hello docker compose -f oci://localhost:5443/lab/vars:1 up -d -y; echo "exit status $?"
time="2026-09-30T02:15:55Z" level=warning msg="The \"REGION\" variable is not set. Defaulting to a blank string."
Your compose stack "oci://localhost:5443/lab/vars:1" is stored in "/home/learner/.cache/docker-compose/e010919dcff513681c762f4eb47a4bf2152859ef2d8be2d31d6c21d54eb4cd2b"
 Network run_default Creating 
…
 Container run-app-1 Started 
exit status 0
```

`run` asks the same, and has no `-y`:

```console runnable
$ GREETING=hello docker compose -f oci://localhost:5443/lab/vars:1 run --rm app echo one-off < /dev/null; echo "exit status $?"
…
Do you want to proceed with these variables? [Y/n]: operation cancelled by user
exit status 1
$ GREETING=hello docker compose -f oci://localhost:5443/lab/vars:1 run --rm -y app sh -c 'echo $GREETING' < /dev/null; echo "exit status $?"
unknown shorthand flag: 'y' in -y
exit status 1
```

In a script, answer the question on stdin, and add `-T` so the container does not ask for a terminal:

```console runnable
$ echo y | GREETING=hello docker compose -f oci://localhost:5443/lab/vars:1 run --rm -T app sh -c 'echo $GREETING'; echo "exit status $?"
…
Do you want to proceed with these variables? [Y/n]:  Network run_default Creating 
…
 Container run-app-run-8f1e07c65a78 Created 
hello
exit status 0
```

The "stored in" line comes before the table, not after the answers as in the docs' example. A project with no variables gets no table at all.

### Remote includes

A project can include a published project. `base:1` holds a `cache` service, and a local `compose.yaml` in `~/lab/cid/inc` includes it:

```console runnable
$ docker compose -f base.yaml publish localhost:5443/lab/base:1; echo "exit status $?"
 cache Skipped 
 localhost:5443/lab/base:1 publishing 
 localhost:5443/lab/base:1 published 
exit status 0
$ cat compose.yaml
include:
  - oci://localhost:5443/lab/base:1
services:
  app:
    image: busybox:1.37
    depends_on: [cache]
$ docker compose config --services < /dev/null; echo "exit status $?"
cache
app
exit status 0
```

Publishing a file with a remote include is allowed, since the consumer can fetch it too:

```console runnable
$ docker compose publish localhost:5443/lab/withinc:1; echo "exit status $?"
 cache Skipped 
 app Skipped 
 localhost:5443/lab/withinc:1 publishing 
 localhost:5443/lab/withinc:1 published 
exit status 0
```

`up` from the registry then warns:

```console runnable
$ docker compose -f oci://localhost:5443/lab/withinc:1 up -d < /dev/null; echo "exit status $?"

Warning: This Compose project includes files from remote sources:
  - oci://localhost:5443/lab/withinc:1

Remote includes could potentially be malicious. Make sure you trust the source.
Do you want to continue? [y/N]: operation cancelled by user
exit status 1
```

The warning fires because the project has a remote `include`, but the list shows the `-f` references, not the included one: `base:1` is not named. `-y` skips it:

```console runnable
$ docker compose -f oci://localhost:5443/lab/withinc:1 up -d -y; echo "exit status $?"
Your compose stack "oci://localhost:5443/lab/withinc:1" is stored in "/home/learner/.cache/docker-compose/96686a87a9a45b44de0e3c007fc4ab60c2254a9f18a86bb754e2027e1c528de0"
 Network run_default Creating 
…
 Container run-cache-1 Started 
 Container run-app-1 Starting 
 Container run-app-1 Started 
exit status 0
```

The local `compose.yaml` with the same remote include asks nothing, because the first `-f` is local:

```console runnable
$ docker compose up -d < /dev/null; echo "exit status $?"
 Network inc_default Creating 
…
 Container inc-cache-1 Started 
 Container inc-app-1 Starting 
 Container inc-app-1 Started 
exit status 0
```

### Remote extends

`extends.file` can also be `oci://…`. A published template:

```yaml
services:
  webapp:
    image: busybox:1.37
    command: sleep infinity
    privileged: true
```

```console runnable
$ docker compose publish localhost:5443/lab/templates:1; echo "exit status $?"
 webapp Skipped 
 localhost:5443/lab/templates:1 publishing 
 localhost:5443/lab/templates:1 published 
exit status 0
$ cat compose.yaml
services:
  app:
    extends:
      file: oci://localhost:5443/lab/templates:1
      service: webapp
```

The local file looks harmless. Publish it and run it from the registry:

```console runnable
$ docker compose publish localhost:5443/lab/rx:1; echo "exit status $?"
 app Skipped 
 localhost:5443/lab/rx:1 publishing 
 localhost:5443/lab/rx:1 published 
exit status 0
$ crane manifest localhost:5443/lab/rx:1 | jq -r '.layers[].annotations["com.docker.compose.file"]'; crane blob localhost:5443/lab/rx@sha256:bd69f2241abc562f9dbce348be675bfde94c27d899c7200d557be340dfaa28f0
compose.yaml
services:
  app:
    extends:
      file: oci://localhost:5443/lab/templates:1
      service: webapp
$ docker compose -f oci://localhost:5443/lab/rx:1 up -d < /dev/null; echo "exit status $?"
Your compose stack "oci://localhost:5443/lab/rx:1" is stored in "/home/learner/.cache/docker-compose/54965ce0db41c5a806301faef2aebc4a61cb7381cb65de032c1ba4694470ac90"
 Network run_default Creating 
…
 Container run-app-1 Started 
exit status 0
$ docker inspect run-app-1 --format '{{.HostConfig.Privileged}}'
true
```

No prompt, and the container runs privileged. The remote-include warning counts `include` entries only, and the file has no variables, so neither prompt had anything to show. `config` is the only way to see it before it runs:

```console runnable
$ docker compose -f oci://localhost:5443/lab/rx:1 config < /dev/null; echo "exit status $?"
name: run
services:
  app:
    command:
      - sleep
      - infinity
    image: busybox:1.37
    networks:
      default: null
    privileged: true
networks:
  default:
    name: run_default
exit status 0
```

```quiz
id: remote-extends-prompt
question: "Which of these runs with no prompt at all, with no input on stdin?"
options:
  - text: "`docker compose -f oci://…/rx:1 up -d`, where rx:1 extends a service from another `oci://` artifact and has no variables."
    correct: true
  - text: "`docker compose -f oci://…/withinc:1 up -d`, where withinc:1 includes another `oci://` artifact."
    why: "A remote include triggers the 'files from remote sources' warning when the first -f is remote."
  - text: "`GREETING=hi docker compose -f oci://…/vars:1 up -d`, where vars:1 uses `${GREETING}`."
    why: "Any variable in a remote project brings up the table and its question."
  - text: "`docker compose -f oci://…/vars:1 run --rm app`"
    why: "run asks the same questions as up."
explain: "Remote extends are not counted as remote includes. Read `config` before running a project you did not write."
```

## The trust model

The docs' page on trust starts from one rule (from the docs):

> Docker Compose treats every Compose file as trusted input. When a Compose file requests elevated privileges, host filesystem access, or any other configuration, Compose applies it as written. This is the same behavior as passing flags directly to `docker run`.

The prompts above are the only warnings, and `privileged: true` from a remote `extends` passed without one. The docs list fields to look for before running a file you did not write (from the docs):

| Field | Effect |
| --- | --- |
| `privileged` | Grants the container full access to the host |
| `cap_add` | Adds Linux capabilities such as `SYS_ADMIN` or `NET_RAW` |
| `security_opt` | Configures security profiles including seccomp and AppArmor |
| `volumes` / bind mounts | Mounts host directories into the container |
| `network_mode: host` | Shares the host network stack |
| `pid: host` | Shares the host PID namespace |
| `devices` | Exposes host devices to the container |
| `image` | Pulls and runs an arbitrary container image |
| `env_file`, `label_file`, `secrets`/`configs` (`file:`), `include`, `extends` | Read files from the host, directly or through symlinks resolved from a remote checkout, and can surface their contents during configuration loading |
| `provider` | Runs the binary named by `provider.type` on the host, outside any container, when you run `up`, `down`, or `stop` |

The file-reading row is easy to show. Publish only rewrites `env_file` and local `extends` paths, so an absolute `label_file` is published as written:

```console runnable
$ cat compose.yaml
services:
  app:
    image: busybox:1.37
    label_file: /etc/os-release
$ docker compose publish localhost:5443/lab/labels:1 < /dev/null; echo "exit status $?"
 app Skipped 
 localhost:5443/lab/labels:1 publishing 
 localhost:5443/lab/labels:1 published 
exit status 0
$ crane blob localhost:5443/lab/labels@sha256:356e3430806e585b400d074d7e5421581d381397978223b95ce6bb21367c0f2d
services:
  app:
    image: busybox:1.37
    label_file: /etc/os-release
```

No check noticed it. On the consumer's machine, `config` reads the consumer's `/etc/os-release` and prints it as labels, before any container exists:

```console runnable
$ docker compose -f oci://localhost:5443/lab/labels:1 config < /dev/null | head -12
name: run
services:
  app:
    image: busybox:1.37
    labels:
      BUG_REPORT_URL: https://gitlab.alpinelinux.org/alpine/aports/-/issues
      HOME_URL: https://alpinelinux.org/
      ID: alpine
      NAME: Alpine Linux
      PRETTY_NAME: Alpine Linux v3.24
      VERSION_ID: 3.24.2
    label_file:
```

`up` would put those values on the container, where anyone who can read the container's labels sees them. The docs (from the docs): "Compose does not confine reads to the project directory. Treat a Compose project as code you run, not data you inspect."

Their advice, in short:

- Read `docker compose -f oci://… config` before `up` or `create` for anything you have not audited. It resolves every `include`, `extends`, override and variable.
- Accept the prompts only when you know every reference in the chain; check nested `include` and `extends` too, not only the top file.
- In CI, avoid public or unverified Compose files, review updates like code, and mount the Docker socket read-only where possible.
- Keep artifacts in a registry you control, and restrict who can push.
- Pin remote references to digests.

## Tags move, digests stay

The docs (from the docs): "Tags are mutable, meaning anyone with push access to a registry can overwrite a tag silently, so a reference you reviewed last week may point to different content today." The tag `shop:1.0` has digest `026f22a8…`. Change the worker's command to `sleep 3600` and publish to the same tag:

```console runnable
$ docker compose publish localhost:5443/lab/shop:1.0; crane digest localhost:5443/lab/shop:1.0
 web Skipped 
 worker Skipped 
 localhost:5443/lab/shop:1.0 publishing 
 localhost:5443/lab/shop:1.0 published 
sha256:2e4f285f3ec24a52c31c45a4a48aa5735be867949573406653bd7764f995f4a4
$ docker compose -f oci://localhost:5443/lab/shop:1.0 config --format json < /dev/null | jq -c '.services.worker.command'
["sleep","3600"]
$ docker compose -f oci://localhost:5443/lab/shop@sha256:026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684 config --format json < /dev/null | jq -c '.services.worker.command'
["sleep","infinity"]
```

The tag gives the new file; `@sha256:…` still gives the one that was reviewed. Old versions stay in the cache, one folder per digest:

```console runnable
$ ls ~/.cache/docker-compose/
026f22a867156754408b87f7c30f322c615697f29206f11e5d619bd8ab2ec684
2e4f285f3ec24a52c31c45a4a48aa5735be867949573406653bd7764f995f4a4
7fae2358c25e5e5306878bd9f3d094c968c52959cd6b6db84fadeb7f40a4e9b7
8d95cff3c9a71b30702db95ad6728a89951a89fc85ca837aa2e82e87498aa322
e010919dcff513681c762f4eb47a4bf2152859ef2d8be2d31d6c21d54eb4cd2b
f969a7bc3d10aad9a007f3e919b433c1795f369a66e7fa3b020d7be23bf7c1ac
```

Pin the same way in `include`, as the docs show:

```yaml
include:
  - oci://registry.example.com/base@sha256:a1b2c3d4...
```

A pinned project still pulls images by tag unless it was published with `--resolve-image-digests`. Pin both: the digest of the artifact fixes the files, and `image-digests.yaml` inside it fixes the images.

```command
id: publish-pinned
question: "In the project's folder, publish it to `localhost:5443/lab/shop:2.0` with every image pinned to its current digest."
accept:
  - docker compose publish --resolve-image-digests localhost:5443/lab/shop:2.0
pattern: '^docker compose publish (-y |--yes )?--resolve-image-digests (-y |--yes )?localhost:5443/lab/shop:2\.0$'
placeholder: docker compose publish …
```

## --app: the images next to the project

`--app` publishes the project and copies every service's image into the same repository (from the help: "Published compose application (includes referenced images)"):

```console runnable
$ docker compose publish --app -y localhost:5443/lab/shop:app; echo "exit status $?"
 web Skipped 
 worker Skipped 
 localhost:5443/lab/shop:app publishing 
 localhost:5443/lab/shop:app published 
exit status 0
$ crane ls localhost:5443/lab/shop
1.0
1.0-oci10
1.0-pinned
app
latest
$ crane manifest localhost:5443/lab/shop:app | jq -c '{mediaType, artifactType, layers: [.layers[].mediaType]}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","artifactType":"application/vnd.docker.compose.project","layers":["application/vnd.docker.compose.file+yaml","application/vnd.docker.compose.file+yaml"]}
```

The tag `app` is an ordinary project manifest with two layers: `compose.yaml` and `image-digests.yaml`, because `--app` turns on `--resolve-image-digests`. The images went elsewhere: publish pushed an image index **without a tag**, whose `subject` is the project manifest. The OCI referrers API is the standard way to find such an index, and `registry:3` does not have it:

```console runnable
$ curl -s --cacert /home/learner/lab/cid/regtls/ca.crt -u dev:lab-pass-7 https://localhost:5443/v2/lab/shop/referrers/sha256:a1249d475a568eb2eafd4e3e8d8633ec786cefc72342a45fffe8cfaa26b416e9
404 page not found
```

The registry's storage lists every manifest in the repository, and one of them has a subject:

```console runnable
$ docker exec regtls ls /var/lib/registry/docker/registry/v2/repositories/lab/shop/_manifests/revisions/sha256 | wc -l
25
```

Checked one by one with `crane manifest … | jq`, those 25 are: the five project manifests published so far, the `1.0-oci10` manifest, the `busybox:1.37` index `bdf57e52…` and its 17 platform manifests, and this index:

```console runnable
$ crane manifest localhost:5443/lab/shop@sha256:d8e54ba63f1fbfbd53906b8df6084451557ceeb6109034aa08ac2f00256851f4 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.index.v1+json",
      "digest": "sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e",
      "size": 9535,
      "annotations": {
        "containerd.io/distribution.source.docker.io": "library/busybox"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.index.v1+json",
      "digest": "sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e",
      "size": 9535,
      "annotations": {
        "containerd.io/distribution.source.docker.io": "library/busybox"
      }
    }
  ],
  "subject": {
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "digest": "sha256:a1249d475a568eb2eafd4e3e8d8633ec786cefc72342a45fffe8cfaa26b416e9",
    "size": 1546,
    "annotations": {
      "com.docker.compose.version": "5.5.1"
    },
    "artifactType": "application/vnd.docker.compose.project"
  },
  "annotations": {
    "com.docker.compose.version": "5.5.1"
  }
}
$ crane digest localhost:5443/lab/shop:app
sha256:a1249d475a568eb2eafd4e3e8d8633ec786cefc72342a45fffe8cfaa26b416e9
```

- `manifests` has one entry per service, `web` and `worker`, so the same busybox index appears twice. Each is the whole multi-platform index, and every platform's manifest and layers were copied into `lab/shop`.
- `containerd.io/distribution.source.docker.io: library/busybox` records where the copy came from.
- `subject` points at `shop:app`'s manifest. That link is what lets a registry with the referrers API list the index under the project.

The index is not a project, so `-f oci://` refuses it:

```console runnable
$ docker compose -f oci://localhost:5443/lab/shop@sha256:d8e54ba63f1fbfbd53906b8df6084451557ceeb6109034aa08ac2f00256851f4 config --services < /dev/null; echo "exit status $?"
OCI index localhost:5443/lab/shop@sha256:d8e54ba63f1fbfbd53906b8df6084451557ceeb6109034aa08ac2f00256851f4 doesn't refer to compose artifacts
exit status 1
```

Consumers still run `-f oci://…/shop:app`, and the images come from wherever `image-digests.yaml` says, `docker.io` here. `--app` makes a second copy in your registry; it does not redirect the pulls.

## Services that build

A service with both `build:` and `image:` is published with its image: publish pushes the image first, as `docker compose push` would.

```console runnable
$ cat compose.yaml
services:
  api:
    build: .
    image: localhost:5443/lab/api:1.0
$ docker compose publish localhost:5443/lab/built:1; echo "exit status $?"
 localhost:5443/lab/api:1.0 Pushing 
 localhost:5443/lab/api:1.0 tag does not exist: localhost:5443/lab/api:1.0 
 localhost:5443/lab/built:1 publishing 
 localhost:5443/lab/built:1 published 
exit status 0
```

The image was never built, so there was nothing to push, and publish went on: it pushes images with failures ignored. The project was published and exit status is 0, and a consumer would fail to pull `localhost:5443/lab/api:1.0`. Build first:

```console runnable
$ docker compose build --quiet api; echo "exit status $?"
 Image localhost:5443/lab/api:1.0 Building 
 Image localhost:5443/lab/api:1.0 Built 
exit status 0
$ docker compose publish localhost:5443/lab/built:1; echo "exit status $?"
 localhost:5443/lab/api:1.0 Pushing 
 e1717c72db32  
 af820adcc158  
 44136fa355b3  
 localhost:5443/lab/api:1.0 Pushed 
 localhost:5443/lab/built:1 publishing 
 localhost:5443/lab/built:1 published 
exit status 0
$ crane ls localhost:5443/lab/api; crane manifest localhost:5443/lab/built:1 | jq -r '.layers[].annotations["com.docker.compose.file"]'
1.0
compose.yaml
```

The three short IDs are the image's blobs as they are pushed. `Skipped`, seen everywhere else, is what the same step prints for a service that has an image but no `build:`.

## Practice

```task
id: publish-and-run
title: Publish a project and run it from the registry
goal: |
  A registry with TLS and a password runs on `localhost:5443`: user **`dev`**, password **`lab-pass-7`**. Its CA is `~/lab/cid/regtls/ca.crt`, and you are logged out.

  `~/lab/cid/task/compose.yaml` is project `stack`, with an `env_file`. Publish it to **`localhost:5443/lab/stack:1.0`** so that consumers get the env file and images pinned to digests. Then, from another folder, start the project from the registry, not from the local file.
setup: |
  @include shared/ocireg.sh
  # This task runs busybox:1.37 but never asked for it, so it inherited whatever an earlier
  # lesson left in the image store. A run where that image's config blob was missing failed every
  # task here with `failed to read config content: NotFound`. A pull is a no-op when it is intact
  # and repairs it when it is not.
  docker pull -q busybox:1.37 >/dev/null 2>&1
  docker compose -p stack down -v >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/task /home/learner/lab/cid/task-run && mkdir -p /home/learner/lab/cid/task /home/learner/lab/cid/task-run
  printf 'name: stack\nservices:\n  web:\n    image: busybox:1.37\n    command: sleep infinity\n    env_file: web.env\n' > /home/learner/lab/cid/task/compose.yaml
  printf 'GREETING=hello-from-registry\n' > /home/learner/lab/cid/task/web.env
hints:
  - "Compose's registry client does not read `/etc/docker/certs.d`. Put `SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt` in front of each `docker compose` command that talks to the registry."
  - "`docker login localhost:5443 -u dev --password-stdin` stores the password where publish looks for it."
  - "`--with-env` uploads the env file, and `--resolve-image-digests` adds `image-digests.yaml`."
  - "`docker compose -f oci://localhost:5443/lab/stack:1.0 up -d -y` runs it; `-y` answers the prompts."
checks:
  - name: The artifact has the file, the env file and the pinned images
    run: "SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt crane manifest localhost:5443/lab/stack:1.0 | jq -r '[.layers[] | .annotations[\"com.docker.compose.file\"] // .mediaType] | join(\" \")'"
    expect: compose.yaml application/vnd.docker.compose.envfile image-digests.yaml
  - name: stack-web-1 runs from the cache, with a pinned image
    run: |
      raw=$(docker inspect stack-web-1 --format '{{.State.Running}} {{index .Config.Labels "com.docker.compose.project.working_dir"}} {{.Config.Image}}' 2>&1)
      printf '%s\n' "$raw" | grep -o '^true /home/learner/.cache/docker-compose/[0-9a-f]* docker.io/library/busybox:1.37@sha256:' | sed 's|compose/[0-9a-f]*|compose/<digest>|'
      # when the grep matches nothing the check used to print nothing, which is how this item
      # failed three full runs without ever saying what went wrong. Show the raw inspect and
      # what the project and the cache actually hold.
      printf '%s\n' "$raw" | grep -q '^true /home/learner/.cache/docker-compose/' || { printf 'inspect: %s\n' "$raw"; \
        docker ps -a --filter label=com.docker.compose.project=stack --format '{{.Names}} {{.Status}}' 2>&1; \
        ls /home/learner/.cache/docker-compose 2>&1 | head -5; }
    expect: 'true /home/learner/.cache/docker-compose/<digest> docker.io/library/busybox:1.37@sha256:'
  - name: The env file reached the container
    run: docker exec stack-web-1 printenv GREETING
    expect: hello-from-registry
solution: |
  echo lab-pass-7 | docker login localhost:5443 -u dev --password-stdin
  cd /home/learner/lab/cid/task
  SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt docker compose publish --with-env --resolve-image-digests localhost:5443/lab/stack:1.0
  cd /home/learner/lab/cid/task-run
  SSL_CERT_FILE=/home/learner/lab/cid/regtls/ca.crt docker compose -f oci://localhost:5443/lab/stack:1.0 up -d -y
```

```exercise
id: publishable-compose
title: Make a project publishable without prompts
prompt: |
  The checks run `docker compose publish --dry-run localhost:5443/lab/shop:1 < /dev/null` on this file. With no one to answer, every prompt is a "no", and publish refuses the file outright anyway. Change it so publish goes through: no literal passwords (each consumer sets `DB_PASSWORD` in their environment), the database keeps its data in a named volume `pgdata` instead of a folder, and `api` is published as the image `localhost:5443/lab/api:1.0`.
file: /home/learner/lab/cid/ex/compose.yaml
lang: yaml
starter: |
  services:
    api:
      build: ./api
      environment:
        DB_HOST: db
        DB_PASSWORD: change-me-now
    db:
      image: postgres:18
      environment:
        POSTGRES_PASSWORD: change-me-now
      volumes:
        - ./data:/var/lib/postgresql
before: |
  mkdir -p /home/learner/lab/cid/ex/api && printf 'FROM busybox:1.37\n' > /home/learner/lab/cid/ex/api/Dockerfile
checks:
  - name: publish goes through with nobody to answer
    run: cd /home/learner/lab/cid/ex && docker compose publish --dry-run localhost:5443/lab/shop:1 < /dev/null > /home/learner/lab/cid/ex/publish.log 2>&1; echo "exit status $?"
    expect: exit status 0
  - name: No password is written in the file
    run: grep -c change-me-now /home/learner/lab/cid/ex/compose.yaml
    expect: "0"
  - name: The database keeps its data in the named volume pgdata
    run: cd /home/learner/lab/cid/ex && docker compose config --format json 2>/dev/null | jq -r '.services.db.volumes[0] | .type + " " + .source + " " + .target'
    expect: volume pgdata /var/lib/postgresql
  - name: api is built and published as localhost:5443/lab/api:1.0
    run: cd /home/learner/lab/cid/ex && docker compose config --format json 2>/dev/null | jq -r '.services.api.image + " " + (.services.api.build != null | tostring)'
    expect: localhost:5443/lab/api:1.0 true
solution: |
  services:
    api:
      build: ./api
      image: localhost:5443/lab/api:1.0
      environment:
        DB_HOST: db
        DB_PASSWORD: ${DB_PASSWORD}
    db:
      image: postgres:18
      environment:
        POSTGRES_PASSWORD: ${DB_PASSWORD}
      volumes:
        - pgdata:/var/lib/postgresql
  volumes:
    pgdata:
```

```mistakes Common mistakes
- **Publishing to a plain-HTTP registry.** Compose's client always uses HTTPS; the daemon's insecure-registries list does not apply to it.
- **Expecting `/etc/docker/certs.d` to be read.** It is the daemon's. Give Compose the CA with `SSL_CERT_FILE`, set per command, since it replaces the system bundle.
- **Trusting the docs' limitations list.** Bind mounts get a prompt, not a refusal; only local `include` and build-only services are refused.
- **Reading exit status 130 as a crash.** A prompt was answered no, or not at all, and nothing was pushed.
- **Publishing an `env_file` without `--with-env`.** The file is renamed to `<sha256>.env` but not uploaded, so every consumer fails.
- **Publishing with `--with-env` without reading the env file.** Its secrets go to everyone who can pull.
- **Publishing a service with `build:` before building it.** Publish prints `tag does not exist`, exits 0, and consumers cannot pull the image.
- **Reviewing a tag and running it later.** Tags move; pin `oci://…@sha256:…` in `-f` and in `include`, and publish with `--resolve-image-digests`.
- **Trusting the prompts as a review.** The variable table ignores `.env`, the remote-include warning does not name the included artifact, and a remote `extends` gets no warning at all. Read `docker compose -f oci://… config`.
- **Answering `run`'s prompt with `-y`.** Only `up` has it; pipe `y` in and add `-T`.
- **Deleting the project folder to clean up.** A registry project lives in `~/.cache/docker-compose/<digest>/`, which `down` leaves behind.
```
