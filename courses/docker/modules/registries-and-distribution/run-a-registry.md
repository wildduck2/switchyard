---
id: run-a-registry
title: Running a registry
summary: "The `registry:3` image you have been pushing to since [[images-and-registries]] is CNCF Distribution, the same code behind Docker Hub's first registry and many others. Run it properly: read its configuration and change it with a file or environment variables, keep its data in a named volume, see how it stores repositories and blobs on disk, and watch its health and metrics."
minutes: 15
objectives:
  - Configure registry:3 with a configuration file and with REGISTRY_ environment variables
  - Keep a registry's data in a named volume, and move it there from an anonymous one
  - Explain the storage layout, and read the registry's health check and metrics
sources:
  - title: "Distribution: configuring a registry"
    url: https://distribution.github.io/distribution/about/configuration/
  - title: "Distribution: deploying a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
resources:
  - title: Storage drivers
    url: https://distribution.github.io/distribution/storage-drivers/
    kind: reference
    note: "filesystem, inmemory, s3, azure and gcs, with their options."
  - title: registry on Docker Hub
    url: https://hub.docker.com/_/registry
    kind: reference
    note: "The Docker Official Image, and its tags."
  - title: CNCF Distribution
    url: https://github.com/distribution/distribution
    kind: tool
    note: "The source, releases and issues of the registry."
---

## What runs in registry:3

`registry:3` is **CNCF Distribution** version 3, the reference implementation of the OCI Distribution specification:

```console
$ docker exec registry registry --version
registry github.com/distribution/distribution/v3 3.1.2
$ docker image inspect -f '{{json .Config.Volumes}} {{json .Config.ExposedPorts}} {{json .Config.Cmd}}' registry:3
{"/var/lib/registry":{}} {"5000/tcp":{}} ["/etc/distribution/config.yml"]
```

Its command is the path of its configuration file. The one in the image:

```yaml
version: 0.1
log:
  level: debug
  fields:
    service: registry
    environment: development
storage:
    delete:
      enabled: true
    cache:
        blobdescriptor: inmemory
    filesystem:
        rootdirectory: /var/lib/registry
    tag:
      concurrencylimit: 5
http:
    addr: :5000
    debug:
        addr: :5001
        prometheus:
            enabled: true
            path: /metrics
health:
  storagedriver:
    enabled: true
    interval: 10s
    threshold: 3
```

It stores images as files under `/var/lib/registry`, allows deletes, listens on 5000, and serves health and metrics on a second port, 5001, which is not published. It logs at `debug`, which is noisy for anything but a lab.

## Changing the configuration

There are two ways, and they combine:

- **A file of your own**, mounted over `/etc/distribution/config.yml`. It replaces the image's file completely, so it must contain everything you need.
- **Environment variables** that override single keys of whatever file is used. The name is `REGISTRY_` followed by the key's path in capitals, joined by `_`: `log.level` is `REGISTRY_LOG_LEVEL`, and `storage.delete.enabled` is `REGISTRY_STORAGE_DELETE_ENABLED`.

```sh
docker run -d --name registry -p 5000:5000 -e REGISTRY_LOG_LEVEL=info registry:3
```

At `info`, the log keeps the start-up messages, errors, and one access-log line per request:

```console
$ docker logs registry
time="…" level=warning msg="No HTTP secret provided - generated random secret. This may cause problems with uploads if multiple registries are behind a load-balancer. To provide a shared secret, fill in http.secret in the configuration file or set the REGISTRY_HTTP_SECRET environment variable." …
time="…" level=info msg="redis not configured" …
time="…" level=info msg="Starting upload purge in 47m0s" …
time="…" level=info msg="debug server listening :5001"
time="…" level=info msg="listening on [::]:5000" …
172.17.0.1 - - [28/Sep/2026:05:41:21 +0000] "GET /v2/_catalog HTTP/1.1" 200 20 "" "curl/8.22.0"
```

The warning matters once you run several copies behind a load balancer: an upload that starts on one and continues on another is signed with the **HTTP secret**, so all of them need the same `http.secret`. They also need shared storage, and a shared Redis for the cache that the "redis not configured" line mentions.

```command
id: env-delete
question: "Run `registry:3` as **registry** on port 5000, with deletes turned **off** through an environment variable."
accept:
  - docker run -d --name registry -p 5000:5000 -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3
  - docker run -d -p 5000:5000 --name registry -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3
pattern: '^(?=.*\s-d\b)(?=.*\s--name[ =]registry\b)(?=.*\s-p 5000:5000\b)(?=.*\s-e REGISTRY_STORAGE_DELETE_ENABLED=false\b)docker run .*\sregistry:3$'
placeholder: docker run …
```

## Where the images are

The image declares `/var/lib/registry` a volume. Run it without `-v` and Docker creates an **anonymous volume** for it, as [[storage]] showed: it has no name you would recognize, and `docker rm -v` or `docker volume prune -a` deletes it with every image in it. Give a registry a **named volume**, or a bind mount on storage you back up:

```sh
docker run -d --name registry --restart unless-stopped -p 5000:5000 \
  -v registry-data:/var/lib/registry registry:3
```

Inside the volume, content and names are kept apart:

```console
$ ls /var/lib/registry/docker/registry/v2
blobs  repositories
$ ls /var/lib/registry/docker/registry/v2/repositories/lab/b/_manifests
revisions  tags
$ cat /var/lib/registry/docker/registry/v2/repositories/lab/b/_manifests/tags/1/current/link
sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d
```

```diagram registry-storage-layout
A tag is a file that holds a digest; each repository has link files for the manifests and layers it may use; the content itself is stored once, in blobs, by digest.
```

- **`blobs/sha256/<first two>/<digest>/data`** holds every layer, config and manifest, once, however many repositories use it.
- **`repositories/<name>/_manifests/tags/<tag>/current/link`** is a tag: a small file containing a digest.
- **`_manifests/revisions`** and **`_layers`** hold link files for the manifests and blobs that repository may serve. A blob that is only in another repository is refused, which is why two repositories can share content without seeing each other's.

Since everything is plain files, a copy of the directory is a complete backup, and a restore is putting it back. For a registry that is serving, stop it first, or put it in read-only mode as the lesson on garbage collection does, so no upload is half-written.

Beyond one machine's disk, the `storage` section takes other drivers, such as `s3`, `azure` and `gcs`, so that several registry containers share one bucket:

```yaml
storage:
  s3:
    region: eu-west-1
    bucket: team-registry
```

```quiz
id: shared-blobs
question: "`team/api:1` and `team/worker:1` are both built on the same 30 MB base layer. How much space does that layer take in the registry?"
options:
  - text: "30 MB: it is one blob, and each repository has a link to it"
    correct: true
  - text: "60 MB: each repository keeps its own copy"
    why: "Repositories hold link files; the content is under blobs, once per digest."
  - text: "Nothing, until someone pulls it"
    why: "A push uploads the blob; it is stored then."
explain: "Content is addressed by digest and stored once."
```

## Health and metrics

The debug server on port 5001 answers `/debug/health`, which is `{}` while the storage driver works, and `/metrics` in Prometheus format:

```console
$ docker exec registry wget -qO- localhost:5001/debug/health
{}
$ docker exec registry wget -qO- localhost:5001/metrics | grep '^registry_http_requests_total'
registry_http_requests_total{code="200",handler="blob",method="get"} 1
registry_http_requests_total{code="200",handler="blob",method="head"} 2
registry_http_requests_total{code="200",handler="manifest",method="get"} 1
registry_http_requests_total{code="201",handler="blob_upload",method="post"} 3
registry_http_requests_total{code="201",handler="blob_upload_chunk",method="put"} 2
```

Publish it only to your monitoring network, if at all: `-p 127.0.0.1:5001:5001` keeps it on the host. [[debugging]] shows how Prometheus scrapes such an endpoint.

## Practice

```task
id: registry-volume
title: Give the registry a named volume
goal: |
  The registry **registry** on port 5000 keeps `team/api:1` and `team/api:2` in an anonymous volume. Replace it with a registry of the same name and port that keeps its data in the named volume **registry-data** and restarts unless stopped. Both tags must survive.
hints:
  - "`docker run --rm --volumes-from registry -v registry-data:/new alpine cp -a /var/lib/registry/. /new/` copies the data while the old container is stopped."
  - "Then remove the old container, and run the new one with `-v registry-data:/var/lib/registry --restart unless-stopped`."
setup: |
  mkdir -p /root/lab/reg
  docker rm -f registry >/dev/null 2>&1
  docker volume rm registry-data >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  sleep 1
  for t in 1 2; do docker tag alpine:3.22 localhost:5000/team/api:$t; docker push -q localhost:5000/team/api:$t >/dev/null; docker rmi localhost:5000/team/api:$t >/dev/null; done
checks:
  - name: registry keeps its data in registry-data
    run: docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' registry
    expect: volume registry-data /var/lib/registry
  - name: It restarts unless stopped
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.State.Running}}' registry
    expect: unless-stopped true
  - name: team/api still has both tags
    run: curl -s --max-time 3 localhost:5000/v2/team/api/tags/list
    expect: '{"name":"team/api","tags":["1","2"]}'
    within: 6
solution: |
  docker volume create registry-data
  docker stop registry
  docker run --rm --volumes-from registry -v registry-data:/new alpine:3.22 cp -a /var/lib/registry/. /new/
  docker rm -v registry
  docker run -d --name registry --restart unless-stopped -p 5000:5000 -v registry-data:/var/lib/registry registry:3
```

```exercise
id: registry-config
title: A configuration of your own
prompt: |
  Write `/root/lab/reg/config.yml` for `registry:3`. It must listen on port 5000, log at level **info**, store images under **/data**, allow deletes, use the HTTP secret **lab-secret-19**, and add the response header **X-Served-By: lab-registry** to every response. The checks start it as **cfg-registry** on port 5002 and push to it.
file: /root/lab/reg/config.yml
lang: yaml
starter: |
  version: 0.1
  log:
    level: debug
  http:
    addr: :5000
lint:
  - name: Sets the header under http.headers
    match: 'headers:\s*\n\s+X-Served-By:'
before: |
  docker rm -f cfg-registry >/dev/null 2>&1
  docker run -d --name cfg-registry -p 5002:5000 -v /root/lab/reg/config.yml:/etc/distribution/config.yml:ro registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5002/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5002/check/alpine:1
  docker push -q localhost:5002/check/alpine:1 >/dev/null 2>&1
checks:
  - name: Every response has X-Served-By
    run: curl -sI --max-time 3 localhost:5002/v2/ | tr -d '\r' | grep -i '^x-served-by'
    expect: 'X-Served-By: lab-registry'
  - name: Images are stored under /data
    run: docker exec cfg-registry ls /data/docker/registry/v2/repositories
    expect: check
  - name: Deletes are allowed
    run: |-
      d=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5002/v2/check/alpine/manifests/1 | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}')
      curl -s -o /dev/null -w '%{http_code}' -X DELETE localhost:5002/v2/check/alpine/manifests/$d
    expect: "202"
  - name: It logs at info, with the HTTP secret set
    run: docker logs cfg-registry 2>&1 | grep -e 'level=debug' -e 'No HTTP secret' | wc -l
    expect: "0"
  - name: The secret is lab-secret-19
    run: grep -Eq '^[[:space:]]+secret:[[:space:]]*"?lab-secret-19"?[[:space:]]*$' /root/lab/reg/config.yml && echo set
    expect: set
setup: mkdir -p /root/lab/reg
solution: |
  version: 0.1
  log:
    level: info
  storage:
    filesystem:
      rootdirectory: /data
    delete:
      enabled: true
  http:
    addr: :5000
    secret: lab-secret-19
    headers:
      X-Served-By: [lab-registry]
```

```mistakes Common mistakes
- **No volume.** The images live in an anonymous volume that one `docker rm -v` deletes.
- **A config file with only the keys you changed.** It replaces the image's file; the storage section and the rest must be in it too. Use environment variables to change single keys.
- **Several registries without a shared `http.secret`.** Uploads that move between them fail.
- **Copying the storage directory while pushes run.** Stop the registry, or make it read-only, first.
```
