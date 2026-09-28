---
id: image-mounts
title: Image mounts
summary: "A volume starts empty and a bind mount needs files on the host; an image mount takes its files from another image, read-only. Ship a website, a model or a set of tools as an image of their own, pull it like any other, and mount it into the container that uses it, without copying anything and without rebuilding that container's image."
minutes: 12
objectives:
  - Mount an image, or one folder of it, into a container with `--mount type=image`
  - Build a data image from scratch and serve it from a stock nginx
  - Explain when an image mount is resolved, and ship a new version of the data
  - Borrow tools from another image, and write image mounts in Compose
sources:
  - title: "docker container run: --mount"
    url: https://docs.docker.com/reference/cli/docker/container/run/#mount
  - title: "Compose file reference: volumes, long syntax"
    url: https://docs.docker.com/reference/compose-file/services/#volumes
resources:
  - title: "Image volume source (Kubernetes)"
    url: https://kubernetes.io/docs/concepts/storage/volumes/#image
    kind: reference
    note: "The same idea in Kubernetes: an OCI image mounted into a pod, read-only."
  - title: "busybox on Docker Hub"
    url: https://hub.docker.com/_/busybox
    kind: reference
    note: "Its variants: glibc, uclibc and musl, and which of them are static."
---

## An image, mounted

`--mount type=image` puts an image's files at a path in a container:

```console
$ docker run --rm --mount type=image,source=nginx:alpine,target=/nginx alpine:3.22 ls /nginx/usr/share/nginx/html
50x.html
index.html
$ docker run --rm --mount type=image,source=nginx:alpine,target=/nginx alpine:3.22 touch /nginx/x
touch: /nginx/x: Read-only file system
```

The mount is an overlay of the image's layers, the same snapshots its own containers start from, so nothing is copied, and it is read-only: `readonly=false` is accepted and changes nothing. Only `--mount` has it; `-v site:1:/data` is read as the volume `site` and fails with `invalid mode: /data`.

`image-subpath` mounts one folder of the image, given relative to its root:

```console
$ docker run --rm --mount type=image,source=nginx:alpine,target=/conf,image-subpath=etc/nginx alpine:3.22 ls /conf
conf.d
fastcgi.conf
fastcgi_params
mime.types
modules
nginx.conf
scgi_params
uwsgi_params
```

`image-subpath=/etc/nginx` is refused, `subpath must be a relative path within the volume`, and a folder the image lacks fails the start with `no such file or directory`. The image must already be on the host: `docker run` pulls the image it runs when it is missing, but not one it mounts, and says `No such image: busybox:1.37`.

## Data images

An image does not need a command, or even an operating system. Two lines make one that holds only a website:

```dockerfile
FROM scratch
COPY site/ /
```

```console
$ docker build -q -t site:1 .
sha256:9fe56a5822dfa26a9d9ad405e0717383eaff1400e8caefff9723a1cda1f60538
$ docker image ls site
IMAGE    ID             DISK USAGE   CONTENT SIZE   EXTRA
site:1   9fe56a5822df         11kB         2.77kB
$ docker run --rm site:1
docker: Error response from daemon: no command specified
$ docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine
7493f673000464f40c628b04198625e1dfda2fbc7d0dd6f383a552fb36078130
$ curl -s localhost:8080
<h1>v1</h1>
```

```diagram image-mount
```

It cannot run, but it is an image like any other: it has a digest, goes through registries and caches, and can be signed. The site and the server now change separately: a new page is a new `site` image, and nginx stays the stock image. `docker inspect` lists the mount:

```console
$ docker inspect web -f '{{json .Mounts}}' | jq '.[0] | {Type, Name, RW}'
{
  "Type": "image",
  "Name": "site:1",
  "RW": false
}
$ docker image rm site:1
Error response from daemon: conflict: unable to delete site:1 (must be forced) - container 7493f6730004 is using its referenced image 9fe56a5822df
```

The mount is resolved when the container is created, like the container's own image. Rebuild `site:1` with a new page and restart `web`, and it still serves `v1`; remove `web` and run it again, and it serves `v2`. Giving each version its own tag, `site:2`, and recreating the container keeps that visible.

A volume filled by the copy rule is the other way to get an image's files into a container. It is writable, it copies the files once, and it keeps them when the image changes; an image mount copies nothing and is always exactly its image.

```quiz
id: mount-resolved
question: "`web` mounts `site:1`. You rebuild `site:1` with a new page and run `docker restart web`. What does web serve?"
options:
  - text: "The old page: the mount was resolved when web was created"
    correct: true
  - text: "The new page: a restart mounts the image again"
    why: "A restart keeps the container as it was created, image mounts included."
  - text: "Nothing: the old image was deleted by the rebuild"
    why: "An image a container uses stays until that container is gone."
  - text: "An error, because the tag moved"
    why: "The container refers to the image it resolved, not to the tag."
explain: "Remove web and run it again, or better, tag the new build site:2 and recreate web with it."
```

## Tools from another image

An image mount also lends tools to a container whose image has none. `traefik/whoami` is a single program in a scratch image, with no shell; a static busybox mounted beside it gives it one, for as long as that container lives:

```console
$ docker run -d --name who -p 8081:80 --mount type=image,source=busybox:1.37-musl,target=/tools traefik/whoami:v1.11
$ docker exec who sh
OCI runtime exec failed: exec failed: unable to start container process: exec: "sh": executable file not found in $PATH
$ docker exec -e PATH=/tools/bin who sh -c 'ls /'
dev
etc
proc
sys
tools
usr
whoami
```

The tools must not need libraries the container lacks. `busybox:1.37` is linked against glibc, and in the scratch image its shell fails with `exec /tools/bin/sh: no such file or directory`: the file is there, and its dynamic loader is not. The `musl` variant is static.

## In Compose

The long syntax of `volumes` takes `type: image`, with the subpath under `image`:

```yaml
services:
  web:
    image: nginx:alpine
    ports: ["8080:80"]
    volumes:
      - type: image
        source: site:1
        target: /usr/share/nginx/html
        image:
          subpath: public
```

Unlike `docker run`, `docker compose up` pulls a missing image it mounts, as it pulls the services' images.

```command
id: mount-subpath
question: "Run alpine:3.22 with nginx:alpine's /etc/nginx mounted at /conf, and list /conf."
accept:
  - docker run --rm --mount type=image,source=nginx:alpine,target=/conf,image-subpath=etc/nginx alpine:3.22 ls /conf
  - docker run --mount type=image,source=nginx:alpine,target=/conf,image-subpath=etc/nginx alpine:3.22 ls /conf
pattern: '^docker (container )?run( --rm)? --mount (?=\S*type=image)(?=\S*(source|src)=nginx:alpine)(?=\S*(target|dst|destination)=/conf)(?=\S*image-subpath=etc/nginx)\S+( --rm)? alpine:3\.22 ls /conf$'
placeholder: docker run …
```

## Practice

```task
id: site-image
title: A website as an image
goal: |
  `/root/lab/m06/images/site` holds a website. Build it into the image **site:1**, from `scratch`, with the site's files at the image's root. Then run **web** from `nginx:alpine`, detached, published on port 8080, serving `site:1` through an image mount at `/usr/share/nginx/html`.
hints:
  - "`FROM scratch` and `COPY site/ /` in `/root/lab/m06/images/Dockerfile`."
  - "`--mount type=image,source=site:1,target=/usr/share/nginx/html`"
setup: |
  docker rm -f web >/dev/null 2>&1; docker image rm site:1 >/dev/null 2>&1
  mkdir -p /root/lab/m06/images/site && cd /root/lab/m06/images && rm -f Dockerfile
  printf '<h1>Harbor Lights</h1>\n<p>Open every evening.</p>\n' > site/index.html
checks:
  - name: site:1 is one layer from scratch, with index.html at its root
    run: docker image inspect site:1 -f '{{len .RootFS.Layers}}' && docker run --rm --mount type=image,source=site:1,target=/s alpine:3.22 ls /s
    expect: |-
      1
      index.html
  - name: web mounts site:1 at nginx's document root
    run: docker inspect web -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}'
    expect: true nginx:alpine image site:1 /usr/share/nginx/html
  - name: Port 8080 serves the site
    run: curl -s localhost:8080 | head -1
    expect: <h1>Harbor Lights</h1>
    wait: 5
solution: |
  cd /root/lab/m06/images
  printf 'FROM scratch\nCOPY site/ /\n' > Dockerfile
  docker build -t site:1 .
  docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine
```

```task
id: ship-v2
title: Ship the next version
goal: |
  **web** serves **site:1** through an image mount, and the page in `/root/lab/m06/images/site` has changed since. Ship it as **site:2**, and have web, still `nginx:alpine` on port 8080, serve site:2. site:1 must keep the old page.
hints:
  - "A restart keeps the image the container mounted when it was created."
setup: |
  docker rm -f web >/dev/null 2>&1; docker image rm site:1 site:2 >/dev/null 2>&1
  mkdir -p /root/lab/m06/images/site && cd /root/lab/m06/images
  printf 'FROM scratch\nCOPY site/ /\n' > Dockerfile
  printf '<h1>Harbor Lights</h1>\n' > site/index.html
  docker build -q -t site:1 . >/dev/null
  docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine >/dev/null
  printf '<h1>Harbor Lights, now with lunch</h1>\n' > site/index.html
checks:
  - name: site:2 holds the new page, site:1 the old one
    run: for t in 1 2; do docker run --rm --mount type=image,source=site:$t,target=/s alpine:3.22 cat /s/index.html; done
    expect: |-
      <h1>Harbor Lights</h1>
      <h1>Harbor Lights, now with lunch</h1>
  - name: web mounts site:2
    run: docker inspect web -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}'
    expect: true nginx:alpine image site:2 /usr/share/nginx/html
  - name: Port 8080 serves the new page
    run: curl -s localhost:8080
    expect: <h1>Harbor Lights, now with lunch</h1>
    wait: 5
solution: |
  cd /root/lab/m06/images
  docker build -t site:2 .
  docker rm -f web
  docker run -d --name web -p 8080:80 --mount type=image,source=site:2,target=/usr/share/nginx/html nginx:alpine
```

```task
id: borrowed-shell
title: A shell on loan
goal: |
  **who** runs `traefik/whoami:v1.11`, published on port 8081, and its image has no shell. Run it again, with the same image and port, with the files of `busybox:1.37-musl` mounted at `/tools`, so that `docker exec -e PATH=/tools/bin who sh` gives you a shell in it.
hints:
  - "`busybox:1.37` would not do: it needs glibc, which the whoami image lacks."
  - "The image must be on the host before `docker run` can mount it: `docker pull busybox:1.37-musl`."
setup: |
  docker rm -f who >/dev/null 2>&1; docker image rm busybox:1.37-musl >/dev/null 2>&1
  docker run -d --name who -p 8081:80 traefik/whoami:v1.11 >/dev/null
checks:
  - name: who still runs whoami on 8081
    run: docker inspect who -f '{{.State.Running}} {{.Config.Image}}' && curl -s localhost:8081 | grep -c '^Hostname:'
    expect: |-
      true traefik/whoami:v1.11
      1
    wait: 5
  - name: busybox:1.37-musl is mounted at /tools, read-only
    run: docker inspect who -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}} {{.RW}}{{end}}'
    expect: image busybox:1.37-musl /tools false
  - name: A shell runs in who
    run: docker exec -e PATH=/tools/bin who sh -c 'ls /whoami && echo shell'
    expect: |-
      /whoami
      shell
solution: |
  docker pull busybox:1.37-musl
  docker rm -f who
  docker run -d --name who -p 8081:80 --mount type=image,source=busybox:1.37-musl,target=/tools traefik/whoami:v1.11
```

```exercise
id: docs-compose
title: Only the public folder
prompt: |
  The image `docs:1` holds a website in `/public` and unfinished pages in `/drafts`. Write a Compose file for the project `docs` with one service, `web`, from `nginx:alpine`, published on port **8082**, that serves `docs:1`'s `/public` folder, and only that, through an image mount at `/usr/share/nginx/html`.

  The checker starts the project.
file: /root/lab/m06/images/docs/compose.yaml
lang: yaml
starter: |
  name: docs
  services:
    web:
      image: nginx:alpine
lint:
  - name: Uses an image mount
    match: 'type: *image'
  - name: Mounts a subpath of the image
    match: 'subpath:'
setup: |
  mkdir -p /root/lab/m06/images/docs/src/public /root/lab/m06/images/docs/src/drafts && cd /root/lab/m06/images/docs
  docker compose down >/dev/null 2>&1; docker image rm docs:1 >/dev/null 2>&1
  printf '<h1>Tide tables</h1>\n' > src/public/index.html
  printf '<h1>Unfinished</h1>\n' > src/drafts/index.html
  printf 'FROM scratch\nCOPY src/ /\n' > Dockerfile
  docker build -q -t docs:1 . >/dev/null
checks:
  - name: The project starts
    run: cd /root/lab/m06/images/docs && docker compose up -d >/dev/null 2>&1; docker compose ps --format '{{.Service}} {{.State}}'
    expect: web running
  - name: Port 8082 serves the public page
    run: sleep 1; curl -s localhost:8082
    expect: <h1>Tide tables</h1>
  - name: web sees public's files and nothing else
    run: docker exec docs-web-1 ls /usr/share/nginx/html
    expect: index.html
  - name: The mount is docs:1, read-only
    run: docker inspect docs-web-1 -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.RW}}{{end}}'
    expect: image docs:1 false
solution: |
  name: docs
  services:
    web:
      image: nginx:alpine
      ports:
        - "8082:80"
      volumes:
        - type: image
          source: docs:1
          target: /usr/share/nginx/html
          image:
            subpath: public
```

```mistakes Common mistakes
- **`-v image:/path`.** Only `--mount type=image` mounts an image; `-v` reads the name as a volume.
- **Expecting to write to an image mount.** It is read-only, whatever `readonly=` says.
- **A leading slash in `image-subpath`.** It is relative to the image's root.
- **Restarting to pick up a rebuilt image.** The mount was resolved at creation; recreate the container, ideally with a new tag.
- **Mounting tools built for another libc.** A dynamically linked program fails with `no such file or directory` where its loader is missing.
```
