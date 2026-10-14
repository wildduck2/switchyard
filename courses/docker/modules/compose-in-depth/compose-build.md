---
id: compose-build
title: "The build section, key by key"
summary: "A service's `build` section tells Compose how to make its image. This lesson runs every key of the Compose Build Specification that shapes a normal build, with real output: how Compose turns the section into a Bake file and hands it to `docker buildx bake`, where the context and the Dockerfile come from (paths, `~`, git repositories, and the files Bake refuses to read), `dockerfile_inline` and its two kinds of `$`, build arguments from the file, `.env`, the shell, `--build-arg` and the proxy settings, `target`, `tags` and `labels`, what `up` does when a service has both `image` and `build`, `pull`, `no_cache`, the settings of the build's `RUN` containers, and the classic builder that still runs when BuildKit is off. It also shows five places where the docs no longer match Compose v5.5.1."
minutes: 53
objectives:
  - Read the Bake definition Compose builds with `docker compose build --print`, and name the target, tags, labels and output of every service
  - Point `context` and `dockerfile` at folders, files and git repositories, and fix the error Bake gives for files outside the project folder
  - Write `dockerfile_inline` and `args` with the right number of `$`, and predict which value every build argument gets, including the proxy variables
  - Set `target`, `tags` and `labels`, and predict what `down --rmi` removes
  - Predict whether `up` pulls, builds or does neither for a service with both `image` and `build`, and control it with `pull_policy`, `pull` and `no_cache`
  - Set `network`, `extra_hosts`, `shm_size` and `ulimits` for `RUN` steps, and know which keys the classic builder ignores or refuses
sources:
  - title: Compose Build Specification
    url: https://docs.docker.com/reference/compose-file/build/
  - title: docker compose build
    url: https://docs.docker.com/reference/cli/docker/compose/build/
  - title: "Services: pull_policy"
    url: https://docs.docker.com/reference/compose-file/services/#pull_policy
resources:
  - title: Compose source
    url: https://github.com/docker/compose/tree/main/pkg/compose
    kind: tool
    note: "pkg/compose/build.go (which services are built, build arguments, image labels), build_bake.go (the Bake file and command line), build_classic.go (the classic builder), pull.go (pulling before building) and image_pruner.go (down --rmi). Quoted here from v5.5.1."
  - title: Bake file reference
    url: https://docs.docker.com/build/bake/reference/
    kind: docs
    note: "Every attribute of the target that Compose writes, such as `shm-size`, `extra-hosts` and `no-cache-filter`."
---

The build-and-operate lesson used `build` for one thing: making the image of a service instead of pulling it. This lesson goes through the section key by key. The next lesson covers the keys that need more than a folder and a Dockerfile: secrets, SSH, caches, extra contexts, other services' images, platforms, privileges and attestations.

`build` takes two forms. A string is the path to the build context, a folder with a `Dockerfile` in it:

```yaml
services:
  web:
    build: ./web
```

A mapping sets the context and everything else:

```yaml
services:
  backend:
    build:
      context: backend
      dockerfile: ../backend.Dockerfile
      args:
        GIT_COMMIT: cdc3b19
```

Every capture below ran in a folder under `~/lab/cb`, so the project name is the folder's name, with Docker CLI 29.8.1, Compose v5.5.1 and Buildx v0.37.1. The builder is the default one: the `docker` driver, BuildKit v0.33.0 inside the Engine, with the containerd image store. A registry for the captures that push and pull runs at `localhost:5000`.

Lines that start with a space, such as ` Image shop-web Building `, are Compose's progress events. Lines that start with `#` and a number come from BuildKit, one number per step.

## How Compose builds: a Bake file

This project has the three services from the docs' illustrative example, with a small change: the third builds from a Dockerfile written in the Compose file, and its name has a dot in it.

```console runnable
$ cat compose.yaml
services:
  web:
    build: ./web
  backend:
    image: example/database
    build:
      context: backend
      dockerfile: ../backend.Dockerfile
  tool.cli:
    build:
      dockerfile_inline: |
        FROM busybox:1.37
        RUN echo tool > /id
```

Compose does not build images itself. It writes the build sections as a **Bake** file, the JSON form of what the Bake module writes in HCL, and runs `docker buildx bake` on it. `docker compose build --print` shows that file without building anything:

```console runnable
$ docker compose build --print
{
  "group": {
    "default": {
      "targets": [
        "tool_cli",
        "web",
        "backend"
      ]
    }
  },
  "target": {
    "backend": {
      "context": "/home/learner/lab/cb/shop/backend",
      "dockerfile": "/home/learner/lab/cb/shop/backend.Dockerfile",
      "labels": {
        "com.docker.compose.project": "shop",
        "com.docker.compose.service": "backend",
        "com.docker.compose.version": "5.5.1"
      },
      "tags": [
        "example/database"
      ],
      "output": [
        "type=docker"
      ]
    },
    "tool_cli": {
      "context": "/home/learner/lab/cb/shop",
      "dockerfile-inline": "FROM busybox:1.37\nRUN echo tool \u003e /id\n",
      "labels": {
        "com.docker.compose.project": "shop",
        "com.docker.compose.service": "tool.cli",
        "com.docker.compose.version": "5.5.1"
      },
      "tags": [
        "shop-tool.cli"
      ],
      "output": [
        "type=docker"
      ]
    },
    "web": {
      "context": "/home/learner/lab/cb/shop/web",
      "dockerfile": "/home/learner/lab/cb/shop/web/Dockerfile",
      "labels": {
        "com.docker.compose.project": "shop",
        "com.docker.compose.service": "web",
        "com.docker.compose.version": "5.5.1"
      },
      "tags": [
        "shop-web"
      ],
      "output": [
        "type=docker"
      ]
    }
  }
}
time="2026-09-30T04:37:42Z" level=warning msg="No services to build"
```

- `group.default.targets`: the targets Bake builds when it is given no names. Compose puts every service it is about to build here.
- `target`: one entry per service with a `build` section. The name is the service's name with every `.` turned into `_`, because Bake target names cannot contain dots: `tool.cli` becomes `tool_cli`. If two services end up with the same name, Compose adds `_` to the second.
- `context`: always an absolute path. `web`'s `./web` and `backend`'s `backend` are resolved from the project folder, and `tool.cli`, which sets no context, gets the project folder itself: a missing `context` means `.`.
- `dockerfile`: resolved from the context, not from the project folder. `backend`'s `../backend.Dockerfile` goes up from `~/lab/cb/shop/backend` to `~/lab/cb/shop/backend.Dockerfile`. `web` sets no `dockerfile`, so Compose fills in `Dockerfile`, and it is resolved the same way.
- `dockerfile-inline`: the text of `dockerfile_inline`. `\u003e` is the `>` of `> /id`: Go's JSON encoder writes `<`, `>` and `&` as `\u003c`, `\u003e` and `\u0026`, and any JSON reader, such as `jq -r`, turns them back.
- `labels`: three labels Compose adds to every image it builds, naming the project, the service and the Compose version.
- `tags`: the image name. `backend` sets `image`, so its tag is `example/database`. The others have no `image`, and Compose names their images `<project>-<service>`: `shop-web` and `shop-tool.cli`. The dot is fine in an image name.
- `output: type=docker`: load the result into the Engine's image store, where `docker images` and `docker run` find it.
- `No services to build`: `--print` builds nothing, and Compose prints this warning whenever a build ends with no images built.

Now the real build:

```console runnable
$ docker compose build
 Image shop-web Building 
 Image example/database Building 
 Image shop-tool.cli Building 
#1 [internal] load local bake definitions
#1 reading from stdin 1.32kB done
#1 DONE 0.0s
…
#2 [web internal] load build definition from Dockerfile
…
#3 [tool_cli internal] load build definition from Dockerfile
…
#4 [backend internal] load build definition from backend.Dockerfile
…
#11 [web 2/2] COPY index.html /www/
#11 DONE 0.0s
…
#12 [web] exporting to image
#12 exporting layers 0.0s done
#12 exporting manifest sha256:2a1042fbb6d0c950ef5db28cf8e2fe407f0ed0b7863664bf95a315a4cbf5b9a0 done
#12 exporting config sha256:6c105333caabd45b03d8ecdb2ca1961fba86200b4246474f25a28ff486404e34 done
#12 exporting attestation manifest sha256:d2c9ad0f5b2dc752d1b6215bcd10d8d32cea02ad75f32c0b4e8b41eac63d76d7 0.0s done
#12 exporting manifest list sha256:9d1c0f80a5d01e5ecf28a5c4ef035ab18dc3233d9b6299d2a672e68a9dca3a01 0.0s done
#12 naming to docker.io/library/shop-web:latest done
#12 unpacking to docker.io/library/shop-web:latest done
#12 DONE 0.1s
…
#16 [web] resolving provenance for metadata file
#16 DONE 0.0s
…
 Image shop-tool.cli Built 
 Image shop-web Built 
 Image example/database Built 
```

- `Image … Building` and `Image … Built`: Compose's own events, one pair per image.
- `#1 [internal] load local bake definitions`, `reading from stdin 1.32kB`: Bake reads the file Compose wrote to its standard input, the same JSON as `--print`.
- `[web internal]`, `[tool_cli internal]`, `[backend internal]`: all three targets build at the same time, in one BuildKit session, and each step carries its target's name.
- `exporting attestation manifest` and `exporting manifest list`: with the containerd image store, BuildKit adds a provenance attestation to every image. The next lesson reads it.
- `naming to docker.io/library/shop-web:latest`: the tag from the Bake file, in its full form.
- `resolving provenance for metadata file`: Bake writes the result, including each image's digest, to a metadata file that Compose reads afterwards.

The images and their labels:

```console runnable
$ docker image ls --format "{{.Repository}}:{{.Tag}}" | sort
busybox:1.37
example/database:latest
shop-tool.cli:latest
shop-web:latest
$ docker image inspect -f '{{json .Config.Labels}}' shop-web
{"com.docker.compose.project":"shop","com.docker.compose.service":"web","com.docker.compose.version":"5.5.1"}
```

The whole Bake command line shows up in an error message later in this lesson. It is:

```text
/usr/libexec/docker/cli-plugins/docker-buildx bake --file - --progress rawjson --metadata-file /tmp/compose-build-metadataFile-….json --allow fs.read=<each local context> --progress=quiet
```

- `--file -`: the Bake file comes from standard input.
- `--progress rawjson`: BuildKit's progress comes back as JSON, which Compose turns into the `#` lines or its own display.
- `--metadata-file`: where Bake writes the image digests.
- `--allow fs.read=…`: Compose allows Bake to read every local context. The section on files outside the project folder shows why this matters.
- `--progress=quiet`: added by `-q`.

### When Compose does not use Bake

From the source (`pkg/compose/build_bake.go`):

```go
func buildWithBake(dockerCli command.Cli) (bool, error) {
	enabled, err := dockerCli.BuildKitEnabled()
	…
	if !enabled {
		return false, nil
	}

	_, err = manager.GetPlugin("buildx", dockerCli, &cobra.Command{})
	if err != nil {
		if errdefs.IsNotFound(err) {
			logrus.Warnf("buildx Docker CLI plugin not found: falling back to the classic builder. " +
				"BuildKit-only build features (multi-arch, secrets, ssh, additional contexts, ...) will not be available")
			return false, nil
		}
		…
```

Compose uses Bake whenever BuildKit is on and the `buildx` plugin is installed. It uses the **classic builder**, the Engine's old builder from before BuildKit, in two cases: `DOCKER_BUILDKIT=0`, or no `buildx` plugin, with this warning (captured with the plugin moved out of the way for a moment):

```console runnable
$ docker compose build -q 2>&1 | head -4
time="2026-09-30T05:03:14Z" level=warning msg="buildx Docker CLI plugin not found: falling back to the classic builder. BuildKit-only build features (multi-arch, secrets, ssh, additional contexts, ...) will not be available"
 Image classic-app Building 
 Image classic-app Building 
Sending build context to Docker daemon     357B
```

The classic builder gets its own section at the end.

Two settings in the docs no longer do anything. The "Build dependent images" page says to "run Compose with the `COMPOSE_BAKE=true` variable set in your environment", or to set `"build": "bake"` under `plugins.compose` in `~/.docker/config.json`. Compose v5.5.1 reads neither: `COMPOSE_BAKE` appears nowhere in its code, and its build code reads no `plugins` setting. With both set against Bake, it still loads a Bake definition:

```console runnable
$ DOCKER_CONFIG=/home/learner/dcfg docker compose --progress plain build 2>&1 | sed -n 1,2p
 Image args-app Building 
#1 [internal] load local bake definitions
$ DOCKER_CONFIG=/home/learner/dcfg COMPOSE_BAKE=false docker compose --progress plain build 2>&1 | sed -n 1,2p
 Image args-app Building 
#1 [internal] load local bake definitions
```

Here `~/dcfg/config.json` held `{"plugins": {"compose": {"build": "classic"}}}`, and `DOCKER_CONFIG` points the CLI at that folder.

```diagram compose-build-bake
Compose writes one Bake target per service with a build section, runs docker buildx bake with the file on standard input, and reads the image digests back from the metadata file. The classic builder is used only when BuildKit is off or buildx is missing.
```

```quiz
id: bake-target-name
question: "A project named `shop` has a service `tool.cli` with a `build` section and no `image`. What does `docker compose build --print` call its target, and what does it tag the image?"
options:
  - text: "Target `tool_cli`, tag `shop-tool.cli`"
    correct: true
  - text: "Target `tool.cli`, tag `shop-tool.cli`"
    why: "Bake target names cannot contain dots, so Compose replaces them with `_`."
  - text: "Target `tool_cli`, tag `shop-tool_cli`"
    why: "Only the target name changes. The image name keeps the dot: `<project>-<service>`."
  - text: "Target `shop-tool.cli`, tag `shop_tool.cli`"
    why: "The target is named after the service alone, and the default image name uses `-`."
explain: "The target name is the service name with `.` turned into `_`; the default image name is `<project>-<service>`."
```

## context and dockerfile

`context` is the folder BuildKit can read from: `COPY` and `ADD` take their files from it. `dockerfile` is the file with the build steps, and it can be anywhere.

Three rules, all from the `--print` output above:

- A relative `context` is resolved from the project folder. No `context` means the project folder itself.
- A relative `dockerfile` is resolved from the context. No `dockerfile` means `Dockerfile` in the context.
- A context that does not exist fails at build time, not when the file is loaded:

```console runnable
$ docker compose build; echo "exit $?"
 Image abs-a Building 
#1 [internal] load local bake definitions
#1 reading from stdin 472B done
#1 DONE 0.0s
unable to prepare context: path "/home/learner/lab/cb/abs/nothere" not found

exit 1
```

That project had `build: ./nothere`.

### Absolute paths and `~`

The docs say twice that an absolute path makes Compose warn. For the context: "Compose warns you about the absolute path used to define the build context as those prevent the Compose file from being portable." Compose v5.5.1 does not. `config` and `build` ran without a word on `build: ~/lab/cb/abs/ctx`:

```console runnable
$ docker compose config
name: abs
services:
  a:
    build:
      context: /home/learner/lab/cb/abs/ctx
      dockerfile: Dockerfile
    networks:
      default: null
networks:
  default:
    name: abs_default
$ docker compose build -q; echo "exit $?"
 Image abs-a Building 
 Image abs-a Built 
exit 0
```

The docs' third example service, `build: ~/custom`, works too: `~` is your home folder, and there is no warning either.

```console runnable
$ cat compose.yaml
services:
  custom:
    build: ~/custom
$ docker compose config --format json | jq -c .services.custom.build
{"context":"/home/learner/custom","dockerfile":"Dockerfile"}
$ docker compose build 2>&1 | grep -i -E "warn|Image"; echo "exit ${PIPESTATUS[0]}"
 Image proj-custom Building 
#8 exporting to image
 Image proj-custom Built 
exit 0
```

(`grep -i warn` would have shown a warning. The `#8 exporting to image` line is there only because it contains `image`.)

A path that works on one machine can still be missing on the next, which is the docs' point. Keep contexts inside the project folder.

### Files outside the project folder

Bake guards what it reads from your disk: it reads files under the folder it runs in, the project folder, and any other path needs an `--allow fs.read=<path>` on its command line. Compose adds one for every local context, so a context anywhere works:

```console runnable
$ cat compose.yaml
services:
  app:
    build: /home/learner/lab/cb/files
$ docker compose build -q; echo "exit $?"
 Image proj-app Building 
 Image proj-app Built 
exit 0
```

A `dockerfile` outside the project folder gets no such permission. Inside the project folder, even outside the context, it works:

```console runnable
$ cat compose.yaml
services:
  app:
    build:
      context: ./app
      dockerfile: ../inside.Dockerfile
$ docker compose build -q; echo "exit $?"
 Image proj-app Building 
 Image proj-app Built 
exit 0
```

One folder further out, the build stops:

```console runnable
$ cat compose.yaml
services:
  app:
    build:
      context: ./app
      dockerfile: /home/learner/lab/cb/files/abs.Dockerfile
$ docker compose build -q; echo "exit $?"
 Image proj-app Building 
Your build is requesting privileges for following possibly insecure capabilities:
 - Read access to path ../files/abs.Dockerfile
Pass "--allow=fs.read=../files/abs.Dockerfile" to grant requested privileges.
Your full command with requested privileges:
/usr/libexec/docker/cli-plugins/docker-buildx bake --allow=fs.read=../files/abs.Dockerfile --file - --progress rawjson --metadata-file /tmp/compose-build-metadataFile-f9c3b007-a83b-4b1b-8ac6-a3edde08163e.json --allow fs.read=/home/learner/lab/cb/proj/app --progress=quiet
To disable filesystem entitlements checks, you can set BUILDX_BAKE_ENTITLEMENTS_FS=0 .
additional privileges requested
exit 1
```

- `Read access to path ../files/abs.Dockerfile`: the path relative to the project folder, `~/lab/cb/proj`.
- `Your full command with requested privileges`: the command Compose ran, with the missing `--allow` added. You cannot add it yourself, because `docker compose build` has no flag that passes options to Bake.
- `--allow fs.read=/home/learner/lab/cb/proj/app`: the one permission Compose did add, for the context.
- `BUILDX_BAKE_ENTITLEMENTS_FS=0`: turns the check off. Compose runs Bake with its own environment, so the variable reaches it:

```console runnable
$ BUILDX_BAKE_ENTITLEMENTS_FS=0 docker compose build -q; echo "exit $?"
 Image proj-app Building 
 Image proj-app Built 
exit 0
```

The same check stops a build secret whose file is outside the project folder; the next lesson shows it. The better fix for both is to move the file into the project folder. The classic builder has no such check, and built the same project with the outside Dockerfile.

### A git repository as the context

`context` can be the address of a git repository. The builder clones it; nothing is cloned on your side. To try it without a hosting service, the lab machine serves a repository with `git daemon`, git's read-only server on port 9418, as in the global options lesson (`apk add git-daemon` installs it on Alpine):

```text
git daemon --base-path=/home/learner/lab/cb/git --export-all --reuseaddr --listen=127.0.0.1 --detach --pid-file=/home/learner/lab/cb/gd.pid
```

The repository `tools` has two commits on `main`, and the tag `v1` on the first. Its folder `sub` holds a Dockerfile and `tool.txt`, which says `from git main` in the first commit and `from git main, second commit` in the second. The Dockerfile:

```dockerfile
FROM busybox:1.37
COPY tool.txt /tool.txt
CMD ["cat", "/tool.txt"]
```

The address takes a fragment after `#`: a branch, tag or other reference, then optionally `:` and a folder inside the repository to use as the context.

```console runnable
$ cat compose.yaml
services:
  tool:
    build: git://127.0.0.1/tools#v1:sub
  tool-main:
    build:
      context: git://127.0.0.1/tools#main:sub
$ docker compose build -q && docker compose run --rm -q tool && docker compose run --rm -q tool-main
 Image ctx-tool-main Building 
 Image ctx-tool Building 
 Image ctx-tool Built 
 Image ctx-tool-main Built 
from git main
from git main, second commit
$ docker compose config --format json | jq -c ".services | map_values(.build)"
{"tool":{"context":"git://127.0.0.1/tools#v1:sub","dockerfile":"Dockerfile"},"tool-main":{"context":"git://127.0.0.1/tools#main:sub","dockerfile":"Dockerfile"}}
```

- `#v1:sub`: the tag `v1`, folder `sub`. The image has the first commit's file.
- `#main:sub`: the branch `main`, folder `sub`: the second commit.
- `dockerfile: Dockerfile`: resolved inside `sub`, as with a local folder. Compose leaves a git context's `dockerfile` as it is, since there is no local path to resolve.
- `run --rm -q`: runs each image once and removes the container; `-q` hides the pull and create lines.

The `:sub` part matters. Pointing `dockerfile` into the folder is not the same thing, because the context is still the root of the repository:

```console runnable
$ docker compose build -q 2>&1 | grep -v "^ *$"; echo "exit ${PIPESTATUS[0]}"
 Image ctx-tool Building 
sub/Dockerfile:2
--------------------
   1 |     FROM busybox:1.37
   2 | >>> COPY tool.txt /tool.txt
   3 |     CMD ["cat", "/tool.txt"]
   4 |     
--------------------
failed to solve: failed to compute cache key: failed to calculate checksum of ref r52i1w68vew9w7duiybsvygsu::v1njse5z1dwe4yfj7g2wgnbtz: "/tool.txt": not found
exit 1
```

That project had `context: git://127.0.0.1/tools#main` and `dockerfile: sub/Dockerfile`. `COPY tool.txt` looks for `tool.txt` at the root of the context, and it is in `sub`. With `DOCKER_BUILDKIT=0`, the classic builder clones the repository too, and fails the same way: `COPY failed: file not found in build context or excluded by .dockerignore: stat tool.txt: file does not exist`.

A branch name builds whatever commit the branch points to when the build runs. A tag or a full commit ID pins the source.

```quiz
id: dockerfile-outside
question: "The project folder is `/srv/app`. Which `build` section fails with `Your build is requesting privileges for following possibly insecure capabilities`?"
options:
  - text: "`context: .` and `dockerfile: /srv/shared/base.Dockerfile`"
    correct: true
  - text: "`context: /srv/shared` and `dockerfile: base.Dockerfile`"
    why: "The context is outside the project folder, but Compose passes `--allow fs.read` for every local context, and the Dockerfile is inside that context."
  - text: "`context: ./api` and `dockerfile: ../base.Dockerfile`"
    why: "The Dockerfile is outside the context, but `/srv/app/base.Dockerfile` is inside the project folder, which Bake may read."
  - text: "`context: git://127.0.0.1/tools#main:sub`"
    why: "A git context is cloned by the builder; nothing is read from your disk."
explain: "Bake reads the project folder and the contexts Compose allows. A Dockerfile outside both needs `BUILDX_BAKE_ENTITLEMENTS_FS=0`, or better, a move into the project folder."
```

## dockerfile_inline

`dockerfile_inline` holds the Dockerfile itself, in the Compose file. The context still applies: without `context`, it is the project folder. You cannot set both `dockerfile` and `dockerfile_inline`:

```console runnable
$ docker compose build -q; echo "exit $?"
service "app" declares mutualy exclusive dockerfile and dockerfile_inline: invalid compose project
exit 1
```

(`mutualy` is spelled that way in the message.)

The text goes through Compose's interpolation like every other value in the file, so a `$` means a Compose variable. A Dockerfile uses `$` too, for its own variables and for the shell in `RUN`. `$$` is how you write a `$` that Compose leaves alone:

```console runnable
$ cat compose.yaml
services:
  app:
    build:
      dockerfile_inline: |
        FROM busybox:1.37
        ARG GREETING=hello
        ENV GREETING=$${GREETING}
        RUN echo "compose saw ${TAG:-latest}, dockerfile saw $${GREETING}, shell saw $$(uname -s)" > /msg
        CMD ["cat", "/msg"]
      args:
        GREETING: hi
$ TAG=v2 docker compose build -q && docker compose run --rm -q app
 Image inline-app Building 
 Image inline-app Built 
compose saw v2, dockerfile saw hi, shell saw Linux
```

- `${TAG:-latest}`: a Compose variable. Compose replaced it with `v2` from the shell before the build started; without `TAG` it would be `latest`.
- `$${GREETING}`: becomes `${GREETING}` in the Dockerfile, which the builder fills in from the `ARG`, set to `hi` by `args`.
- `$$(uname -s)`: becomes `$(uname -s)`, which the shell in the `RUN` step runs.

`config` prints the file with `$$` still in place, so its output stays a valid Compose file. `--print` shows what Bake gets, and Bake has escaping of its own: Compose turns every `${` into `$${` so that Bake does not treat it as one of its variables, and Bake turns it back.

```console runnable
$ docker compose config --format json | jq -r .services.app.build.dockerfile_inline
FROM busybox:1.37
ARG GREETING=hello
ENV GREETING=$${GREETING}
RUN echo "compose saw latest, dockerfile saw $${GREETING}, shell saw $$(uname -s)" > /msg
CMD ["cat", "/msg"]

$ docker compose build --print 2>/dev/null | jq -r ".target.app[\"dockerfile-inline\"]"
FROM busybox:1.37
ARG GREETING=hello
ENV GREETING=$${GREETING}
RUN echo "compose saw latest, dockerfile saw $${GREETING}, shell saw $(uname -s)" > /msg
CMD ["cat", "/msg"]

```

In the `--print` output, `$(uname -s)` has one `$` and `$${GREETING}` two: only `${` is escaped for Bake. Both reach the builder with one `$`, as the build output showed. These two commands ran without `TAG`, so they show `latest`.

With one `$` where the Dockerfile needed two, nothing fails. Compose treats `${GREETING}` as its own variable, finds it unset in the shell and in `.env`, warns, and writes an empty string into the Dockerfile:

```console runnable
$ cat compose.yaml
services:
  hello:
    image: lab/inline-hello
    build:
      dockerfile_inline: |
        FROM busybox:1.37
        ARG GREETING=hello
        RUN echo "greeting: ${GREETING}" > /msg
        CMD ["cat", "/msg"]
      args:
        GREETING: hi
$ docker compose build -q && docker compose run --rm -q hello
time="2026-09-30T05:03:14Z" level=warning msg="The \"GREETING\" variable is not set. Defaulting to a blank string."
 Image lab/inline-hello Building 
 Image lab/inline-hello Built 
time="2026-09-30T05:03:15Z" level=warning msg="The \"GREETING\" variable is not set. Defaulting to a blank string."
greeting: 
$ docker compose config --format json | jq -r .services.hello.build.dockerfile_inline
time="2026-09-30T05:03:15Z" level=warning msg="The \"GREETING\" variable is not set. Defaulting to a blank string."
FROM busybox:1.37
ARG GREETING=hello
RUN echo "greeting: " > /msg
CMD ["cat", "/msg"]

```

- The warning comes from every command that loads the file, here twice: once for `build` and once for `run`.
- `greeting: `: the Dockerfile the builder got had no variable left. Neither `args: GREETING: hi` nor the `ARG` default `hello` could reach it.
- `config` shows the Dockerfile after interpolation, which is the quickest way to find the mistake.

```quiz
id: inline-dollars
question: "`dockerfile_inline` contains `RUN echo ${NAME} > /name`, the Dockerfile has `ARG NAME=box`, and `NAME` is not set in the shell or `.env`. What is in `/name`?"
options:
  - text: "An empty line, and Compose warns that `NAME` is not set"
    correct: true
  - text: "`box`"
    why: "That needs `$${NAME}`. With one `$`, Compose replaces `${NAME}` before the builder sees it."
  - text: "`${NAME}`"
    why: "Compose interpolates the text; an unset variable becomes an empty string."
  - text: "The build fails with an undefined variable"
    why: "Compose only fails on `${NAME:?message}`. A plain unset variable is a warning and an empty string."
explain: "In `dockerfile_inline`, write `$$` for every `$` that belongs to the Dockerfile or the shell."
```

## args

`args` sets the Dockerfile's build arguments, its `ARG` values. It takes a mapping (`GIT_COMMIT: cdc3b19`) or a list (`- GIT_COMMIT=cdc3b19`), and a list entry can leave out the value. This project tries every way a value can arrive:

```console runnable
$ cat Dockerfile compose.yaml .env
FROM busybox:1.37
ARG GIT_COMMIT
ARG STAGE=from-dockerfile
ARG FROM_ENV
ARG LITERAL
ARG UNSET
RUN echo "GIT_COMMIT=$GIT_COMMIT STAGE=$STAGE FROM_ENV=$FROM_ENV LITERAL=$LITERAL UNSET=${UNSET-unset} HTTP_PROXY=$HTTP_PROXY" > /args
CMD ["cat", "/args"]
services:
  app:
    build:
      context: .
      args:
        - GIT_COMMIT=cdc3b19
        - FROM_ENV
        - LITERAL=$${HOME}
FROM_ENV=from-dotenv
$ docker compose build -q && docker compose run --rm app
 Image args-app Building 
 Image args-app Built 
…
GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET=unset HTTP_PROXY=
```

The elided lines create the network and the one-off container. Each value:

- `GIT_COMMIT=cdc3b19`: set in the file.
- `STAGE=from-dockerfile`: not in `args`, so the `ARG` line's default applies.
- `FROM_ENV=from-dotenv`: listed without a value. Compose looks the name up in its environment, the shell and then `.env`, and found it in `.env`. The docs say such a value "must be obtained by user interaction"; there is no prompt, only this lookup.
- `LITERAL=${HOME}`: `$$` is a literal `$` for Compose. The builder got the text `${HOME}`, and an argument's value is not expanded again, so the `RUN` printed it as it is.
- `UNSET=unset`: declared in the Dockerfile, set nowhere. `${UNSET-unset}` is shell syntax for "the value, or `unset` if the variable is not set at all".
- `HTTP_PROXY=`: empty. It is not declared with `ARG`, and BuildKit fills it in only when a proxy is set; this build had none.

The shell beats `.env`, and `--build-arg` beats the file:

```console runnable
$ FROM_ENV=from-shell docker compose build -q && docker compose run --rm app
 Image args-app Building 
 Image args-app Built 
…
GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-shell LITERAL=${HOME} UNSET=unset HTTP_PROXY=
$ docker compose build -q --build-arg STAGE=from-cli --build-arg GIT_COMMIT=override && docker compose run --rm app
 Image args-app Building 
 Image args-app Built 
…
GIT_COMMIT=override STAGE=from-cli FROM_ENV=from-dotenv LITERAL=${HOME} UNSET=unset HTTP_PROXY=
```

- `--build-arg STAGE=from-cli`: sets an argument the Compose file does not mention. Every service being built gets it.
- `--build-arg GIT_COMMIT=override`: replaces the file's value.

The history of the image records every argument the `RUN` step used, with its value:

```console runnable
$ docker image history --no-trunc --format "{{.CreatedBy}}" args-app | sed -n 2p
RUN |5 GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET= /bin/sh -c echo "GIT_COMMIT=$GIT_COMMIT STAGE=$STAGE FROM_ENV=$FROM_ENV LITERAL=$LITERAL UNSET=${UNSET-unset} HTTP_PROXY=$HTTP_PROXY" > /args # buildkit
```

`|5` counts the five declared arguments, and anyone who pulls the image can read them. Build arguments are not for passwords; the next lesson's build secrets are.

### The proxy arguments

Compose adds four more arguments on its own when your Docker CLI has a proxy configured. From the source (`pkg/compose/build.go`):

```go
// Finally, standard proxy variables based on the Docker client configuration are added, but will not overwrite
// any values if already present.
func resolveAndMergeBuildArgs(proxyConfig map[string]*string, project *types.Project, service types.ServiceConfig, options api.BuildOptions) types.MappingWithEquals {
	result := make(types.MappingWithEquals).
		OverrideBy(service.Build.Args).
		OverrideBy(options.Args).
		Resolve(envResolver(project.Environment))

	// proxy arguments do NOT override and should NOT have env resolution applied,
	// so they're handled last
	for k, v := range proxyConfig {
		if _, ok := result[k]; !ok {
			result[k] = v
		}
	}
	return result
}
```

- `OverrideBy(service.Build.Args)`, then `OverrideBy(options.Args)`: the file's `args`, then `--build-arg` on top.
- `Resolve(envResolver(project.Environment))`: fills in the arguments listed without a value, from the shell and `.env`.
- The proxy loop: adds each proxy variable only if no argument of that name exists yet.

The proxy comes from `proxies` in the CLI's `config.json`. Here `DOCKER_CONFIG=/home/learner/dcfg` points the CLI at a folder whose `config.json` is:

```json
{"proxies": {"default": {"httpProxy": "http://proxy.example.com:3128", "noProxy": "localhost"}}}
```

```console runnable
$ docker compose build --print | jq -c .target.app.args
time="2026-09-30T04:38:16Z" level=warning msg="No services to build"
{"FROM_ENV":"from-dotenv","GIT_COMMIT":"cdc3b19","LITERAL":"$${HOME}"}
$ DOCKER_CONFIG=/home/learner/dcfg docker compose build --print | jq -c .target.app.args
time="2026-09-30T04:38:16Z" level=warning msg="No services to build"
{"FROM_ENV":"from-dotenv","GIT_COMMIT":"cdc3b19","HTTP_PROXY":"http://proxy.example.com:3128","LITERAL":"$${HOME}","NO_PROXY":"localhost","http_proxy":"http://proxy.example.com:3128","no_proxy":"localhost"}
```

- `LITERAL: $${HOME}`: the Bake escaping from the `dockerfile_inline` section. Bake turns it back into `${HOME}`.
- `HTTP_PROXY`, `http_proxy`, `NO_PROXY`, `no_proxy`: `httpProxy` and `noProxy`, in both cases, because tools differ in which one they read.

Now build with the proxy. The image built a moment ago, without a proxy, is in the cache:

```console runnable
$ DOCKER_CONFIG=/home/learner/dcfg docker compose --progress plain build 2>&1 | grep -E "^#[0-9]+ \[2/2\]|CACHED"
#6 [2/2] RUN echo "GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET=${UNSET-unset} HTTP_PROXY=$HTTP_PROXY" > /args
#6 CACHED
$ docker compose run --rm -q app
GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET=unset HTTP_PROXY=
$ DOCKER_CONFIG=/home/learner/dcfg docker compose build -q --no-cache && docker compose run --rm -q app
 Image args-app Building 
 Image args-app Built 
GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET=unset HTTP_PROXY=http://proxy.example.com:3128
```

- `#6 CACHED`: the `RUN` step was not run again. BuildKit leaves the proxy arguments out of the cache key, as the build arguments lesson showed for `docker build`, so a proxy does not count as a change.
- `HTTP_PROXY=` after the cached build: the image is the old one.
- `--no-cache`: the step runs, and sees the proxy.

It works the other way round too. A new proxy value, even from `--build-arg`, reuses the step built with the old one:

```console runnable
$ docker compose build -q --build-arg HTTP_PROXY=http://other.example.com:8080 && docker compose run --rm -q app
 Image args-app Building 
 Image args-app Built 
GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET=unset HTTP_PROXY=http://proxy.example.com:3128
```

That is what you want from a proxy: it changes how a step downloads, not what it makes. If a step's result depends on it, declare it with `ARG HTTP_PROXY`, which puts it back into the cache key.

The history of an image built with the proxy has no trace of it, which keeps a proxy password out of the image. Here `config.json` held the proxy, and `--no-cache` made the step run with it:

```console runnable
$ DOCKER_CONFIG=/home/learner/dcfg docker compose build -q --no-cache
 Image args-app Building 
 Image args-app Built 
$ docker image history --no-trunc --format "{{.CreatedBy}}" args-app | sed -n 2p
RUN |5 GIT_COMMIT=cdc3b19 STAGE=from-dockerfile FROM_ENV=from-dotenv LITERAL=${HOME} UNSET= /bin/sh -c echo "GIT_COMMIT=$GIT_COMMIT STAGE=$STAGE FROM_ENV=$FROM_ENV LITERAL=$LITERAL UNSET=${UNSET-unset} HTTP_PROXY=$HTTP_PROXY" > /args # buildkit
$ docker image inspect -f '{{json .Config.Env}}' args-app
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

- `|5`: the same five arguments as before; `HTTP_PROXY` is not one of them.
- `.Config.Env`: only `PATH`. A proxy argument is not an environment variable of the image either.

```quiz
id: arg-precedence
question: "`args` lists `- REGION` with no value, `.env` has `REGION=eu`, the shell has `REGION=us`, and you run `docker compose build --build-arg REGION=ap`. Which value does the build get?"
options:
  - text: "`ap`"
    correct: true
  - text: "`us`"
    why: "The shell only fills in an argument that has no value after `--build-arg` is applied, and `--build-arg` gave it one."
  - text: "`eu`"
    why: "`.env` is last in line: after `--build-arg`, and after the shell."
  - text: "Nothing, because a listed argument without a value is left unset"
    why: "Compose looks it up in the shell and `.env`. It is unset only if neither has it."
explain: "`--build-arg` over the file's `args`; an argument still without a value is filled in from the shell, then `.env`; proxy variables are added last and never override."
```

```quiz
id: proxy-cache
question: "Your team moves to a new proxy and updates `proxies` in `config.json`. The next `docker compose build` finishes in a second, and a `RUN wget …` step shows `CACHED`. Why?"
options:
  - text: "The proxy arguments are left out of the cache key, so the old step is reused"
    correct: true
  - text: "Compose adds proxy arguments only with `--no-cache`"
    why: "Compose adds them to every build; `--print` shows them. They just do not invalidate the cache."
  - text: "Compose reads `config.json` only once, when the project is created"
    why: "It reads the proxy settings on every build."
  - text: "The `RUN` step does not use the proxy, so BuildKit skips it"
    why: "BuildKit does not look at what a command uses. The cache key decides."
explain: "A proxy changes how a step downloads, not what it makes, so BuildKit ignores it for the cache. Declare `ARG HTTP_PROXY` if a step must rebuild when it changes."
```

## target, tags and labels

### target

`target` picks the stage of a multi-stage Dockerfile to build:

```dockerfile
FROM busybox:1.37 AS base
RUN echo base > /stage

FROM base AS dev
RUN echo dev >> /stage

FROM base AS prod
RUN echo prod >> /stage
CMD ["cat", "/stage"]
```

With `target: dev`, BuildKit runs only the steps `dev` needs; `prod`'s step does not appear:

```console runnable
$ docker compose --progress plain build 2>&1 | grep -E "^#[0-9]+ \[" | sort -u
#1 [internal] load local bake definitions
#2 [internal] load build definition from Dockerfile
#3 [internal] load metadata for docker.io/library/busybox:1.37
#4 [internal] load .dockerignore
#5 [base 1/2] FROM docker.io/library/busybox:1.37@sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
#6 [base 2/2] RUN echo base > /stage
#7 [dev 1/1] RUN echo dev >> /stage
$ docker compose run --rm -q app
base
dev
```

The service sets `command: ["cat", "/stage"]`, because the `dev` stage has no `CMD`. Then `prod`, then no `target` at all, then a stage that does not exist:

```console runnable
$ sed -i "s/target: dev/target: prod/" compose.yaml && docker compose build -q && docker compose run --rm -q app
 Image target-app Building 
 Image target-app Built 
base
prod
$ sed -i "/target: prod/d" compose.yaml && docker compose build -q && docker compose run --rm -q app
 Image target-app Building 
 Image target-app Built 
base
prod
$ sed -i "s/context: ./context: .\n      target: test/" compose.yaml && docker compose build -q; echo "exit $?"
 Image target-app Building 
failed to solve: target stage "test" could not be found

exit 1
```

Without `target`, the build makes the last stage in the file, here `prod`. A misspelt stage fails at build time; `docker compose config` cannot know the stages, because Compose does not read the Dockerfile.

### tags

`tags` gives the built image more names, next to the one from `image`. This project also has a service with list-form labels, used below:

```console runnable
$ cat compose.yaml
services:
  app:
    image: lab/app:1.0
    build:
      context: .
      tags:
        - lab/app:latest
        - localhost:5000/lab/app:1.0
      labels:
        com.example.description: "Accounting webapp"
        com.example.department: Finance
  worker:
    build:
      context: .
      labels:
        - com.example.description=Worker
        - com.example.empty
$ docker compose build -q
 Image lab/app:1.0 Building 
 Image tags-worker Building 
 Image tags-worker Built 
 Image lab/app:1.0 Built 
$ docker images --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -E 'lab/app|tags-worker' | sort
lab/app:1.0 28912f91fee7
lab/app:latest 28912f91fee7
localhost:5000/lab/app:1.0 28912f91fee7
tags-worker:latest 460152563c25
$ docker compose build --print 2>/dev/null | jq -c ".target.app.tags, .target.worker.tags"
["lab/app:latest","localhost:5000/lab/app:1.0","lab/app:1.0"]
["tags-worker"]
```

- Three names, one image ID: a tag is only a name.
- `--print`: the `tags` list, with the `image` name added last.
- Compose's progress uses the `image` name only.

### labels

`labels` puts labels on the image. It takes a mapping or a list, and a list entry without `=` gets an empty value:

```console runnable
$ docker image inspect -f '{{json .Config.Labels}}' lab/app:1.0 | jq -S .
{
  "com.docker.compose.project": "tags",
  "com.docker.compose.service": "app",
  "com.docker.compose.version": "5.5.1",
  "com.example.department": "Finance",
  "com.example.description": "Accounting webapp",
  "from.dockerfile": "yes"
}
$ docker image inspect -f '{{json .Config.Labels}}' tags-worker | jq -c -S .
{"com.docker.compose.project":"tags","com.docker.compose.service":"worker","com.docker.compose.version":"5.5.1","com.example.description":"Worker","com.example.empty":"","from.dockerfile":"yes"}
$ docker compose config --format json | jq -c ".services.worker.build.labels"
{"com.example.description":"Worker","com.example.empty":""}
```

- `from.dockerfile: yes`: a `LABEL` line in the Dockerfile. Build labels are added to the Dockerfile's own.
- `com.docker.compose.*`: Compose's three labels, on every image it builds.
- `com.example.empty: ""`: the list entry without a value.

`build.labels` and the service's own `labels` are different things. The first goes on the image, the second on the container:

```console runnable
$ cat compose.yaml
services:
  app:
    build:
      context: .
      labels:
        com.example.on: image
    labels:
      com.example.on: container
    command: ["true"]
$ docker compose up -d 2>&1 | tail -1
 Container args-app-1 Started 
$ docker image inspect -f '{{index .Config.Labels "com.example.on"}}' args-app; docker inspect -f '{{index .Config.Labels "com.example.on"}}' args-app-1
image
container
```

A container shows its image's labels too, unless it sets the same key, as here.

### What down --rmi removes

`down --rmi local` and `--rmi all` remove built images, but one name per image, not all of them:

```console runnable
$ docker compose down --rmi local 2>&1 | grep -i image
 Dangling images Removing 
 Image lab/app:1.0 Removing 
 Image tags-worker:latest Removing 
 Image lab/app:1.0 Removed 
 Image tags-worker:latest Removed 
 Dangling images Removed 
$ docker images --format '{{.Repository}}:{{.Tag}}' | grep -E 'lab/app|tags-worker' | sort
lab/app:latest
localhost:5000/lab/app:1.0
$ docker compose down --rmi all 2>&1 | grep -i image
 Dangling images Removing 
 Image lab/app:latest Removing 
 Image lab/app:latest Removed 
 Dangling images Removed 
$ docker images --format '{{.Repository}}:{{.Tag}}' | grep -E 'lab/app|tags-worker' | sort
localhost:5000/lab/app:1.0
```

From the source (`pkg/compose/image_pruner.go`), for each image carrying the project's label:

```go
		if shouldPrune {
			images = append(images, img.RepoTags[0])
		}
```

`RepoTags[0]` is the image's first name, in sorted order. Each `down --rmi` removes one name, and the image stays while it has another: the first run removed `lab/app:1.0`, the second `lab/app:latest`, and `localhost:5000/lab/app:1.0` is still there. (`--rmi local` removed `lab/app:1.0` although the service names it in `image`, which the help says `local` keeps; the up and down lesson showed the same thing.) Remove extra tags with `docker rmi`.

```quiz
id: rmi-tags
question: "A service has `image: shop/api:2` and `build.tags: [shop/api:latest]`. After `docker compose build`, what does one `docker compose down --rmi all` leave?"
options:
  - text: "`shop/api:latest`: down removes one name of each built image"
    correct: true
  - text: "Nothing: both names belong to the project"
    why: "down removes `RepoTags[0]` of each labelled image, one name per run."
  - text: "`shop/api:2`, because `--rmi all` removes only images without an `image` name"
    why: "That is `--rmi local`'s description, and even `local` removed named built images in the captures."
  - text: "Both names, because `tags` are not project images"
    why: "The image carries the project's labels, so down finds it. It then removes one of its names."
explain: "The pruner removes the first name in sorted order; `shop/api:2` sorts before `shop/api:latest`. Remove the rest with `docker rmi`."
```

## image and build together

A service with only `build` always has its image built. A service with both `image` and `build` has a name that could also exist in a registry, and the docs describe what Compose does:

> If `pull_policy` is missing from the service definition, Compose attempts to pull the image first and then builds from source if the image isn't found in the registry or platform cache.

That rule is for `up`, `run` and `create`. `docker compose build` always builds.

The project for this section:

```console runnable
$ cat compose.yaml
services:
  app:
    image: localhost:5000/lab/upb:1
    build: .
```

The Dockerfile is `FROM busybox:1.37` and `CMD ["echo", "built here"]`.

### The name exists in the registry

Someone pushed an image under the same name from another Dockerfile, whose `CMD` prints `from the registry`. Nothing is in the local image store:

```console runnable
$ docker compose up 2>&1
 Image localhost:5000/lab/upb:1 Pulling 
 44136fa355b3 Already exists 0B
 3066e2f36233 Download complete 0B
 Image localhost:5000/lab/upb:1 Pulled 
…
Attaching to app-1
 Container upb-app-1 Starting 
app-1  | from the registry
 Container upb-app-1 Started 
app-1 exited with code 0
```

`up` pulled the registry's image and ran it. Your Dockerfile was not used at all. `up --build` builds instead:

```console runnable
$ docker compose up --build 2>&1 | grep -v -E "Container|Attaching|exited|^$"
 Image localhost:5000/lab/upb:1 Building 
#1 [internal] load local bake definitions
…
#6 naming to localhost:5000/lab/upb:1 done
#6 unpacking to localhost:5000/lab/upb:1 done
#6 DONE 0.0s
#7 resolving provenance for metadata file
#7 DONE 0.0s
 Image localhost:5000/lab/upb:1 Built 
app-1  | built here
```

### The name is not in the registry

With `image: localhost:5000/lab/upb:2`, a tag nobody pushed:

```console runnable
$ docker compose up 2>&1
 Image localhost:5000/lab/upb:2 Pulling 
 Image localhost:5000/lab/upb:2 failed to resolve reference "localhost:5000/lab/upb:2": localhost:5000/lab/upb:2: not found 
 Image localhost:5000/lab/upb:2 Building 
#1 [internal] load local bake definitions
…
 Image localhost:5000/lab/upb:2 Built 
…
app-1  | built here
…
```

- `failed to resolve reference …: not found`: the pull failed. Compose shows it as a warning, not an error, because the service can be built.
- `Building`: the build the docs describe.

With the registry stopped, the pull fails another way, and the build still runs:

```console runnable
$ docker compose up 2>&1 | head -3
 Image localhost:5000/lab/upb:2 Pulling 
 Image localhost:5000/lab/upb:2 failed to resolve reference "localhost:5000/lab/upb:2": failed to do request: Head "https://localhost:5000/v2/lab/upb/manifests/2": dial tcp [::1]:5000: connect: connection refused 
 Image localhost:5000/lab/upb:2 Building 
```

From the source (`pkg/compose/pull.go`), each failed pull:

```go
			if err != nil && isServiceImageToBuild(service, project.Services) {
				// image can be built, so we can ignore pull failure
				return nil
			}
```

`isServiceImageToBuild` is true when the service has `build`, or when another service builds an image of the same name.

### The name is already local

When the image exists locally, `up` neither pulls nor builds. Here the lab built the image and pushed it with `docker compose build --push` (the next lesson's flags table), so it is both in the local store and in the registry:

```console runnable
$ docker compose build -q --push && echo "exit $?"
 Image localhost:5000/lab/upb:1 Building 
 Image localhost:5000/lab/upb:1 Built 
exit 0
$ docker images --format '{{.Repository}}:{{.Tag}}' | grep upb; crane ls localhost:5000/lab/upb
localhost:5000/lab/upb:1
1
$ docker compose up 2>&1
 Network upb_default Creating 
 Network upb_default Creating 
 Network upb_default Created 
 Network upb_default Created 
 Container upb-app-1 Creating 
 Container upb-app-1 Created 
Attaching to app-1
 Container upb-app-1 Starting 
app-1  | built here
 Container upb-app-1 Started 
app-1 exited with code 0
```

- `crane ls` lists the repository's tags in the registry: `1`. `--push` pushed the image and kept it in the local store too.
- `up` has no `Pulling` and no `Building` line: the local image is used as it is, even if the Dockerfile has changed since. That is the build-and-operate lesson's rule, and the reason for `up --build`.

The sections above each started after `docker compose down --rmi all`, which removed the local image.

### pull_policy: build

`pull_policy: build` builds on every `up`, and never pulls:

```yaml
services:
  app:
    image: localhost:5000/lab/upb:1
    pull_policy: build
    build: .
```

```console runnable
$ docker compose up 2>&1 | grep -v -E "Network|^$"
 Image localhost:5000/lab/upb:1 Building 
#1 [internal] load local bake definitions
…
#6 exporting manifest sha256:4d9f78ebd447a8c2e6c09b99e5c2131d8132b7ab168129741e9207635d95ee1b done
#6 exporting config sha256:c4295007d92ac6018e017103c3e7d74419fb3fe5e36fe65a5640c25e97db616a done
#6 exporting attestation manifest sha256:0ca1e725f3a34a4e1aeb59127267e867033dc9b24051a70babff053cf476da4e done
#6 exporting manifest list sha256:94cb2e5d2ce29cc283baabd66249ebefdd0e6d0714209626136d843f763d472f done
…
 Image localhost:5000/lab/upb:1 Built 
 Container upb-app-1 Creating 
 Container upb-app-1 Created 
Attaching to app-1
 Container upb-app-1 Starting 
app-1  | built here
 Container upb-app-1 Started 
app-1 exited with code 0
$ docker compose up 2>&1 | grep -v -E "Network|^$"
 Image localhost:5000/lab/upb:1 Building 
#1 [internal] load local bake definitions
…
#6 exporting manifest sha256:4d9f78ebd447a8c2e6c09b99e5c2131d8132b7ab168129741e9207635d95ee1b done
#6 exporting config sha256:c4295007d92ac6018e017103c3e7d74419fb3fe5e36fe65a5640c25e97db616a done
#6 exporting attestation manifest sha256:a7a4e0a741189439da21e2934e52f0b3a20ed18316be7b8b0021a04d6de1a9ad done
#6 exporting manifest list sha256:d6db349ccfe2d54399b36626d83d38c08edad204afea6e701b41065909b26b1d done
…
 Image localhost:5000/lab/upb:1 Built 
Attaching to app-1
 Container upb-app-1 Starting 
app-1  | built here
 Container upb-app-1 Started 
app-1 exited with code 0
```

The second `up` built again, and Compose kept the container: there is no `Creating` line.

- `exporting manifest sha256:4d9f78eb…`: the image for the lab's platform. Every step came from the cache, so it is the same both times.
- `exporting attestation manifest` and `exporting manifest list`: the provenance attestation and the list that holds both manifests. They are new on every build.
- Compose records the platform manifest's digest in the container's `com.docker.compose.image` label, and recreates the container only when it changes. From the source (`pkg/compose/reconcile.go`, `mustRecreate`):

```go
	if oc.ImageDigest != expected.CustomLabels[api.ImageDigestLabel] {
		return true
	}
```

With `pull_policy: build`, an edited source always reaches the container on the next `up`, and an unchanged one leaves it alone.

The other policies, from the images lesson, apply to `image` alone: `always` pulls on every `up` and never builds (a failed pull is still ignored, then the image must already be local); `never` uses only a local image; `missing`, the default, is the rule above.

### pull_refresh_after, which the schema takes and this version ignores

The specification also lists `pull_refresh_after`, a duration that says how long a pulled tag may
be trusted before `pull_policy: always` should go and look again. On Compose 5.5.1 it validates and
then disappears:

```console runnable
$ docker compose config | grep -n pull
10:    pull_policy: always
```

`pull_policy` survives; `pull_refresh_after: 24h` is not in the rendered model at all. That is not
how Compose treats a key it does not know, which a control shows:

```console runnable
$ docker compose config          # with totally_bogus_key: 42 on the service
validating /home/learner/lab/cid/pk/compose.yaml: services.app additional properties 'totally_bogus_key' not allowed
```

An unrecognised key is a validation error, so `pull_refresh_after` is in this version's schema and
accepted - it simply has no effect yet. Worth knowing in both directions: you will not get an error
that tells you it did nothing, and you cannot conclude from a silent `config` that a key works.
Check the rendered model for anything you are relying on.

### A built image replaces the tag it is named after

`image` is the name the built image gets, and a build does not check whether that name was already taken. Here the service names `busybox:1.36`, an image the lab machine had pulled:

```console runnable
$ docker image inspect -f '{{.Id}}' busybox:1.36
sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662
$ docker run --rm busybox:1.36 sh -c "busybox | head -1; cat /mine"
BusyBox v1.36.1 (2023-05-18 22:34:17 UTC) multi-call binary.
cat: can't open '/mine': No such file or directory
$ docker compose build -q; echo "exit $?"
 Image busybox:1.36 Building 
 Image busybox:1.36 Built 
exit 0
$ docker image inspect -f '{{.Id}}' busybox:1.36
sha256:5420ff8ca8f08cfaf95ce6b74e81120a64c6fd961a7e46b02756b74c9c04909c
$ docker run --rm busybox:1.36 sh -c "busybox | head -1; cat /mine"
BusyBox v1.37.0 (2024-09-26 21:31:42 UTC) multi-call binary.
mine
```

The Dockerfile was `FROM busybox:1.37` and `RUN echo mine > /mine`. After the build, `busybox:1.36` is that image, BusyBox 1.37 with a `/mine` file, and every other project on the machine that runs `busybox:1.36` gets it. Give built images names of their own.

```diagram compose-build-image-rules
For a service with image and build, up uses a local image if there is one; otherwise it pulls, and builds only if the pull fails. pull_policy: build builds every time, up --build builds once, and docker compose build always builds.
```

```quiz
id: image-and-build
question: "A service has `image: registry.example.com/team/api:1` and `build: .`, no `pull_policy`, and the image is not in the local store. A colleague already pushed that tag from an older version of the code. What does `docker compose up` run?"
options:
  - text: "The colleague's image, pulled from the registry"
    correct: true
  - text: "An image built from your Dockerfile, because the service has `build`"
    why: "Compose pulls first and builds only when the pull fails. Here it succeeds."
  - text: "Nothing: `up` fails because the local image and the registry disagree"
    why: "There is no local image to disagree with; `up` pulls and runs."
  - text: "Both: it pulls, then builds on top of the pulled image"
    why: "The pull and the build are alternatives. A successful pull means no build."
explain: "With `image` and `build`, `up` pulls a missing image and builds only if the pull fails. Use `up --build`, `pull_policy: build`, or an image name nobody pushes."
```

## pull and no_cache

These two keys tell the builder to ignore what it already has.

### pull

`pull: true` makes the builder fetch the image in `FROM` from its registry, even if the local store has an image of that name. To see the difference, the lab pushed a base image with `v1` in `/base` to the registry, then built a local image under the same name with `v2`:

```console runnable
$ docker run --rm localhost:5000/lab/base:1 cat /base
v2
$ cat Dockerfile compose.yaml
FROM localhost:5000/lab/base:1
CMD ["cat", "/base"]
services:
  local:
    build: .
  fresh:
    build:
      context: .
      pull: true
$ docker compose build -q && docker compose run --rm -q local && docker compose run --rm -q fresh
 Image pull-fresh Building 
 Image pull-local Building 
 Image pull-fresh Built 
 Image pull-local Built 
v2
v1
```

- `local`: the local image, `v2`.
- `fresh`: the registry's, `v1`.

The local image is untouched, and Bake got `pull` for one target only:

```console runnable
$ docker compose build --print 2>/dev/null | jq -c ".target | map_values(.pull)"
{"fresh":true,"local":null}
$ docker run --rm localhost:5000/lab/base:1 cat /base
v2
```

`pull` changes what the build uses, not what `docker images` shows.

`--pull` does the same for every service in one build:

```console runnable
$ docker compose build -q --pull local && docker compose run --rm -q local
 Image pull-local Building 
 Image pull-local Built 
v1
```

`pull: true` also means the registry must be reachable. With it stopped, `fresh` fails and `local` still builds:

```console runnable
$ docker stop labreg >/dev/null && docker compose build -q fresh; echo "exit $?"
 Image pull-fresh Building 
Dockerfile:1

--------------------

   1 | >>> FROM localhost:5000/lab/base:1

   2 |     CMD ["cat", "/base"]

   3 |     

--------------------

failed to solve: localhost:5000/lab/base:1: failed to resolve source metadata for localhost:5000/lab/base:1: failed to do request: Head "https://localhost:5000/v2/lab/base/manifests/1": dial tcp [::1]:5000: connect: connection refused

exit 1
$ docker compose build -q local; echo "exit $?"
 Image pull-local Building 
 Image pull-local Built 
exit 0
```

`pull` is about the build's base images. `pull_policy` is about the service's own `image`. They are separate keys.

### no_cache

`no_cache: true` runs every step of the Dockerfile again, instead of reusing the build cache. This Dockerfile writes a random number, so a step that ran again shows a new one:

```console runnable
$ cat Dockerfile compose.yaml
FROM busybox:1.37
RUN echo "built with random number $RANDOM" > /stamp
CMD ["cat", "/stamp"]
services:
  cached:
    build: .
  fresh:
    build:
      context: .
      no_cache: true
$ docker compose build -q && docker compose run --rm -q cached && docker compose run --rm -q fresh
 Image nocache-fresh Building 
 Image nocache-cached Building 
 Image nocache-cached Built 
 Image nocache-fresh Built 
built with random number 27118
built with random number 27118
$ docker compose build -q && docker compose run --rm -q cached && docker compose run --rm -q fresh
 Image nocache-fresh Building 
 Image nocache-cached Building 
 Image nocache-cached Built 
 Image nocache-fresh Built 
built with random number 27118
built with random number 10094
$ docker compose build -q --no-cache cached && docker compose run --rm -q cached
 Image nocache-cached Building 
 Image nocache-cached Built 
built with random number 25612
```

- First build: both images have `27118`. The two services have the same step, both targets were built in one BuildKit session, and BuildKit ran the step once for both.
- Second build: `cached` reused the step, `fresh` ran it again.
- `--no-cache`: the same for every service in one build.

`no_cache` does not pull. The docs say it: "referenced images can be retrieved from local image store". Add `pull: true` for that.

Compose also reads a key the build reference does not list, `no_cache_filter`: the stages to run again, while the others may use the cache.

```dockerfile
FROM busybox:1.37 AS deps
RUN echo "deps $RANDOM" > /deps
FROM deps AS app
RUN echo "app $RANDOM" > /app
CMD ["cat", "/deps", "/app"]
```

```yaml
services:
  app:
    build:
      context: .
      no_cache_filter: [app]
```

```console runnable
$ docker compose config --format json | jq -c .services.app.build
{"context":"/home/learner/lab/cb/ncf","dockerfile":"Dockerfile","no_cache_filter":["app"]}
$ docker compose build -q && docker compose run --rm -q app
 Image ncf-app Building 
 Image ncf-app Built 
deps 17083
app 25515
$ docker compose build -q && docker compose run --rm -q app
 Image ncf-app Building 
 Image ncf-app Built 
deps 17083
app 5935
$ docker compose build --print 2>/dev/null | jq -c ".target.app[\"no-cache-filter\"]"
["app"]
```

`deps` kept its number, `app` got a new one. It is Bake's `no-cache-filter` and `docker build --no-cache-filter`. Because it is not in the reference, another tool reading the same Compose file may not know it.

```quiz
id: pull-vs-no-cache
question: "A service builds `FROM node:22`. The registry has a newer `node:22` than your local copy. Which `build` setting makes the next `docker compose build` use the newer one?"
options:
  - text: "`pull: true`"
    correct: true
  - text: "`no_cache: true`"
    why: "That runs the Dockerfile's steps again, but on the local `node:22`: base images come from the local store."
  - text: "`pull_policy: always`"
    why: "That pulls the service's own `image` before `up`. It says nothing about the image in `FROM`."
  - text: "Nothing: BuildKit always checks the registry for `FROM`"
    why: "With the docker driver, a base image in the local store is used as it is."
explain: "`pull` refreshes base images, `no_cache` reruns steps, `pull_policy` is about the service's image. `docker compose build --pull --no-cache` does both for every service."
```

## The build's RUN containers: network, extra_hosts, shm_size, ulimits

Every `RUN` step runs in a short-lived container. Four keys set what that container gets. This Dockerfile prints them:

```dockerfile
FROM busybox:1.37
RUN echo "--- /etc/hosts"; cat /etc/hosts; echo "--- shm"; df -h /dev/shm | tail -1; echo "--- nofile $(ulimit -n) nproc $(ulimit -u)"; echo "--- ip"; ip -o addr | awk '{print $2, $4}'
```

First with nothing set:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | sed -n "/--- ip/,/DONE/p"
#6 [2/2] RUN echo "--- /etc/hosts"; cat /etc/hosts; echo "--- shm"; df -h /dev/shm | tail -1; echo "--- nofile $(ulimit -n) nproc $(ulimit -u)"; echo "--- ip"; ip -o addr | awk '{print $2, $4}'
#6 0.067 --- /etc/hosts
#6 0.067 127.0.0.1	localhost buildkitsandbox
#6 0.067 ::1	localhost ip6-localhost ip6-loopback
#6 0.067 --- shm
#6 0.068 shm                      64.0M         0     64.0M   0% /dev/shm
#6 0.068 --- nofile 1048576 nproc unlimited
#6 0.068 --- ip
#6 0.068 lo 127.0.0.1/8
#6 0.068 lo ::1/128
#6 0.068 eth0 172.17.0.2/16
#6 DONE 0.1s
```

- `buildkitsandbox`: the hostname of every build container.
- `64.0M`: the default size of `/dev/shm`.
- `nofile 1048576 nproc unlimited`: the default limits on open files and processes.
- `eth0 172.17.0.2/16`: the build container has its own network namespace, on the Engine's default bridge network.

Then with the three settings:

```console runnable
$ cat compose.yaml
services:
  app:
    build:
      context: .
      extra_hosts:
        - "somehost=162.242.195.82"
        - "otherhost:50.31.209.229"
        - "myhostv6=[::1]"
      shm_size: 256m
      ulimits:
        nproc: 65535
        nofile:
          soft: 20000
          hard: 40000
$ docker compose --progress plain build --no-cache 2>&1 | sed -n "/\[2\/2\] RUN/,/DONE/p" | grep -v "^#[0-9]* \[2/2\]"
#6 0.067 --- /etc/hosts
#6 0.067 127.0.0.1	localhost buildkitsandbox
#6 0.067 ::1	localhost ip6-localhost ip6-loopback
#6 0.067 ::1	myhostv6
#6 0.067 50.31.209.229	otherhost
#6 0.067 162.242.195.82	somehost
#6 0.067 --- shm
#6 0.068 tmpfs                   256.0M         0    256.0M   0% /dev/shm
#6 0.068 --- nofile 20000 nproc 65535
#6 0.068 --- ip
#6 0.068 lo 127.0.0.1/8
#6 0.068 lo ::1/128
#6 0.068 eth0 172.17.0.2/16
#6 DONE 0.1s
$ docker compose build --print 2>/dev/null | jq -c ".target.app | {\"extra-hosts\", \"shm-size\", ulimits}"
{"extra-hosts":{"myhostv6":"::1","otherhost":"50.31.209.229","somehost":"162.242.195.82"},"shm-size":"268435456","ulimits":["nproc=65535","nofile=20000:40000"]}
```

- `extra_hosts`: `name=IP` or `name:IP`, and an IPv6 address may be in brackets. They become a mapping, so the lines in `/etc/hosts` come out sorted by name, not in the file's order.
- `shm_size: 256m`: `/dev/shm` is 256 MB. Compose writes it in bytes: 268435456.
- `ulimits`: a number sets both limits (`nproc`), `soft` and `hard` set them apart (`nofile`). `ulimit -n` shows the soft one.

For the `name:IP` form with an IPv6 address, the first `:` separates:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | grep -E "^#[0-9]+ [0-9.]+ "
#6 0.149 10.0.0.9	myhost4
#6 0.149 ::1	myhostv6
$ docker compose config --format json | jq -c .services.app.build.extra_hosts
["myhost4=10.0.0.9","myhostv6=::1"]
```

That project's Dockerfile ran `RUN grep myhost /etc/hosts`, and its `extra_hosts` were `"myhostv6:::1"` and `"myhost4=10.0.0.9"`: the docs' own example of the `:` form with an IPv6 address.

### network

`network` sets the network of the `RUN` containers. The docs say it is "a mode (`default`, `none`, or `host`), not a network name". With `network: none`, the build container has only its loopback interface:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | sed -n "/--- ip/,/DONE/p"
#6 [2/2] RUN echo "--- /etc/hosts"; cat /etc/hosts; echo "--- shm"; df -h /dev/shm | tail -1; echo "--- nofile $(ulimit -n) nproc $(ulimit -u)"; echo "--- ip"; ip -o addr | awk '{print $2, $4}'
#6 0.034 --- /etc/hosts
#6 0.035 127.0.0.1	localhost buildkitsandbox
#6 0.035 ::1	localhost ip6-localhost ip6-loopback
#6 0.035 --- shm
#6 0.035 shm                      64.0M         0     64.0M   0% /dev/shm
#6 0.035 --- nofile 1048576 nproc unlimited
#6 0.035 --- ip
#6 0.035 lo 127.0.0.1/8
#6 0.035 lo ::1/128
#6 DONE 0.0s
```

A step that downloads fails with `none`, which makes it a good check that a build uses only its context. With `network: host`, the build container shares the network of the machine the Engine runs on:

```console runnable
$ docker compose --progress plain build --no-cache 2>&1 | sed -n "/0.[0-9]* --- ip/,/DONE/p"
#6 0.034 --- ip
#6 0.035 lo 127.0.0.1/8
#6 0.035 lo ::1/128
#6 0.035 eth0 172.19.0.3/16
#6 0.035 docker0 172.17.0.1/16
#6 0.035 docker0 fe80::83b:d4ff:fec7:915f/64
#6 DONE 0.0s
$ ip -o addr | awk "{print \$2, \$4}"
lo 127.0.0.1/8
lo ::1/128
eth0 172.19.0.3/16
docker0 172.17.0.1/16
docker0 fe80::83b:d4ff:fec7:915f/64
```

The same interfaces as the lab machine itself, including `docker0`. Use it to reach a service listening on the machine's own `127.0.0.1`, such as a local package mirror.

A network name, here a user-defined network `labnet` made with `docker network create`, fails with BuildKit:

```console runnable
$ docker compose build -q --no-cache; echo "exit $?"
 Image runopts-app Building 
network mode "labnet" not supported by buildkit - you can define a custom network for your builder using the network driver-opt in buildx create

exit 1
```

The classic builder accepts it, and the build container joins that network; `eth0` is on `labnet`'s subnet, `172.18.0.0/16`:

```console runnable
$ DOCKER_BUILDKIT=0 docker compose build --no-cache 2>&1 | sed -n "/--- ip/,/---> /p"
Step 2/3 : RUN echo "--- /etc/hosts"; cat /etc/hosts; echo "--- shm"; df -h /dev/shm | tail -1; echo "--- nofile $(ulimit -n) nproc $(ulimit -u)"; echo "--- ip"; ip -o addr | awk '{print $2, $4}'
 ---> Running in c91e1e086e89
--- ip
lo 127.0.0.1/8
lo ::1/128
eth0 172.18.0.2/16
 ---> Removed intermediate container c91e1e086e89
```

This `network` is never one of the project's Compose networks, from the top-level `networks` key: a build cannot reach the project's other services by name.

### isolation and -m

`isolation` picks the container technology of the build, as the service key of the same name does; its values are for Windows (`process`, `hyperv`). Compose does not pass it to Bake at all:

```console runnable
$ docker compose build -q; echo "exit $?"
 Image priv-app Building 
 Image priv-app Built 
exit 0
$ docker compose build --print 2>/dev/null | jq -c ".target.app | keys"
["context","dockerfile","labels","output","tags"]
```

That project set `isolation: hyperv` on Linux, and the key is simply missing from the target. The classic builder passes it to the Engine, which refuses it on Linux:

```console runnable
$ DOCKER_BUILDKIT=0 docker compose build -q 2>&1 | grep -v "^ *$"; echo "exit ${PIPESTATUS[0]}"
 Image priv-app Building 
 Image priv-app Building 
Sending build context to Docker daemon     218B
Error response from daemon: unsupported isolation: "hyperv"
exit 1
```

`docker compose build -m 64m` ("Set memory limit for the build container", from the help) is the same story: Bake ignores it and the classic builder applies it. The next section shows both.

```quiz
id: build-network
question: "A `RUN` step must download from a package mirror listening on `127.0.0.1:8080` of the machine that runs the Engine. Which `build` setting lets it?"
options:
  - text: "`network: host`"
    correct: true
  - text: "`network: default`"
    why: "The build container then has its own network namespace, whose `127.0.0.1` is itself."
  - text: "`extra_hosts: [\"mirror=127.0.0.1\"]`"
    why: "That only adds a name for `127.0.0.1`, which is still the build container's own loopback."
  - text: "`network: <the project's network>`"
    why: "BuildKit refuses network names: `not supported by buildkit`. Only the classic builder takes them."
explain: "`host` shares the Engine machine's network with the `RUN` containers. It is one of the three modes BuildKit accepts: `default`, `none`, `host`."
```

## The classic builder

When BuildKit is off or Buildx is missing, Compose sends each build to the Engine's classic builder, one service at a time. Many keys behave differently. The project for this section:

```console runnable
$ cat Dockerfile compose.yaml
FROM busybox:1.37
RUN echo "shm $(df -h /dev/shm | awk 'NR==2{print $2}') nofile $(ulimit -n) memory $(cat /sys/fs/cgroup/memory.max)" > /info
CMD ["cat", "/info"]
services:
  app:
    build:
      context: .
      shm_size: 256m
      ulimits:
        nofile: 20000
      labels:
        com.example.team: web
```

With Bake first, then the classic builder, both with `-m 64m`:

```console runnable
$ docker compose build -q -m 64m && docker compose run --rm -q app
 Image classic-app Building 
 Image classic-app Built 
shm 256.0M nofile 20000 memory max
$ docker image inspect -f '{{json .Config.Labels}}' classic-app | jq -c -S .
{"com.docker.compose.project":"classic","com.docker.compose.service":"app","com.docker.compose.version":"5.5.1","com.example.team":"web"}
$ DOCKER_BUILDKIT=0 docker compose build -m 64m 2>&1
 Image classic-app Building 
 Image classic-app Building 
Sending build context to Docker daemon     359B
Step 1/5 : FROM busybox:1.37
 ---> bdf57e528e45
Step 2/5 : RUN echo "shm $(df -h /dev/shm | awk 'NR==2{print $2}') nofile $(ulimit -n) memory $(cat /sys/fs/cgroup/memory.max)" > /info
 ---> Running in 4bc99d2a9fe3
 ---> Removed intermediate container 4bc99d2a9fe3
 ---> 8231f6dc6e49
Step 3/5 : CMD ["cat", "/info"]
 ---> Running in 9082bf0703b2
 ---> Removed intermediate container 9082bf0703b2
 ---> 16a77e62300a
Step 4/5 : LABEL com.docker.compose.image.builder=classic
 ---> Running in 2abab2bdbfcb
 ---> Removed intermediate container 2abab2bdbfcb
 ---> 13729447c712
Step 5/5 : LABEL com.example.team=web
 ---> Running in 650ddd840a20
 ---> Removed intermediate container 650ddd840a20
 ---> 908c2e480b10
Successfully built 908c2e480b10
Successfully tagged classic-app:latest
 Image classic-app Built 
 Image classic-app Built 
$ docker compose run --rm -q app
shm 64.0M nofile 1048576 memory 67108864
$ docker image inspect -f '{{json .Config.Labels}}' classic-app | jq -c -S .
{"com.docker.compose.image.builder":"classic","com.example.team":"web"}
```

- Bake: `shm_size` and `ulimits` applied, `-m` ignored (`memory max` means no limit).
- Classic: `shm_size` and `ulimits` ignored, `-m` applied (67108864 bytes is 64 MB).
- `Step 4/5 : LABEL com.docker.compose.image.builder=classic`: the classic builder adds labels as extra Dockerfile steps. Compose adds this one to mark the image; Compose's three project labels are missing.
- Every `Image` line appears twice, and the Engine's own step output is printed.

`-q` does not hide the Engine's output. The `labnet` project of the network section, built with `-q`:

```console runnable
$ DOCKER_BUILDKIT=0 docker compose build -q --no-cache; echo "exit $?"
 Image runopts-app Building 
 Image runopts-app Building 
Sending build context to Docker daemon     314B
Step 1/3 : FROM busybox:1.37
 ---> bdf57e528e45
…
Successfully built 30f61d48ed00
Successfully tagged runopts-app:latest
 Image runopts-app Built 
 Image runopts-app Built 
exit 0
```

The classic builder refuses five features outright, each with the same kind of message. With a build secret added to the `classic` project:

```console runnable
$ DOCKER_BUILDKIT=0 docker compose build -q; echo "exit $?"
 Image classic-app Building 
the classic builder doesn't support secrets; building with BuildKit requires the buildx Docker CLI plugin, and DOCKER_BUILDKIT must not be set to 0
exit 1
```

What each key does, from the captures and `pkg/compose/build_classic.go`:

| Key or flag | Bake (BuildKit) | Classic builder |
| --- | --- | --- |
| `context` (folder or git), `dockerfile`, `dockerfile_inline`, `args`, `target`, `tags`, `labels`, `no_cache`, `pull`, `extra_hosts` | used | used |
| Compose's project labels on the image | added | missing; `com.docker.compose.image.builder=classic` instead |
| `network` | `default`, `none`, `host` | also a network name |
| `shm_size`, `ulimits` | used | ignored |
| `isolation`, `-m` | ignored | used |
| `cache_from`, `cache_to`, `provenance`, `sbom`, `entitlements`, `no_cache_filter` | used | ignored |
| `secrets`, `ssh`, `additional_contexts`, `privileged`, more than one of `platforms` | used | refused with an error |
| files outside the project folder | refused unless `BUILDX_BAKE_ENTITLEMENTS_FS=0` | read |
| `-q` | quiet | the Engine's output is printed anyway |

There is little reason to use the classic builder today. Its main use is telling you, by failing, that a machine has no Buildx.

## Practice

```command
id: build-print
question: "Show the Bake definition Compose would build the project from, as JSON, without building anything."
accept:
  - docker compose build --print
pattern: '^docker compose build --print$'
placeholder: docker compose …
```

```task
id: shop-build
title: Describe the api build in compose.yaml
goal: |
  In `~/lab/cbk/shop`, the Dockerfile has three stages, `base`, `prod` and `dev`, and reads the build argument `VERSION`. `.env` sets `VERSION=2.1`. `compose.yaml` only says `build: .` for the service **api**.

  Change **api** so that `docker compose build`:

  - builds the `prod` stage,
  - passes `VERSION` from `.env` as a build argument, without writing `2.1` anywhere in `compose.yaml`,
  - names the image `lab/shop-api:prod`, and tags the same image `lab/shop-api:latest`,
  - puts the label `com.example.team=shop` on the image,
  - gives the `RUN` steps a 256 MB `/dev/shm`.

  Then build it.
setup: |
  docker rmi -f lab/shop-api:prod lab/shop-api:latest shop-api >/dev/null 2>&1
  rm -rf /home/learner/lab/cbk/shop && mkdir -p /home/learner/lab/cbk/shop
  cat > /home/learner/lab/cbk/shop/Dockerfile <<'EOF'
  FROM busybox:1.37 AS base
  ARG VERSION=dev
  RUN echo "version $VERSION" > /version

  FROM base AS prod
  RUN echo "shm $(df -h /dev/shm | awk 'NR==2{print $2}')" > /shm
  CMD ["sh", "-c", "cat /version /shm; echo stage prod"]

  FROM base AS dev
  CMD ["sh", "-c", "cat /version; echo stage dev"]
  EOF
  printf 'VERSION=2.1\n' > /home/learner/lab/cbk/shop/.env
  printf 'services:\n  api:\n    build: .\n' > /home/learner/lab/cbk/shop/compose.yaml
hints:
  - "Without `target`, the builder builds the last stage of the Dockerfile, here `dev`."
  - "`image` names the built image, and `build.tags` adds more names for the same image."
  - "`args: [VERSION]` with no value, or `VERSION: ${VERSION}`, both take the value from the shell or `.env`."
  - "The label belongs under `build.labels`. The service's own `labels` go on the container, not the image."
  - "`shm_size: 256m` under `build`, not on the service."
checks:
  - name: The image runs the prod stage, with VERSION 2.1 and a 256 MB /dev/shm
    run: docker run --rm --pull never lab/shop-api:prod 2>&1
    expect: |-
      version 2.1
      shm 256.0M
      stage prod
  - name: lab/shop-api:latest is the same image, and has the label
    run: echo "$(docker image inspect -f '{{index .Config.Labels "com.example.team"}}' lab/shop-api:latest 2>&1) $([ "$(docker image inspect -f '{{.Id}}' lab/shop-api:prod 2>/dev/null)" = "$(docker image inspect -f '{{.Id}}' lab/shop-api:latest 2>/dev/null)" ] && echo same || echo different)"
    expect: shop same
  - name: The version comes from the environment, not from compose.yaml
    run: cd /home/learner/lab/cbk/shop && echo "$(grep -c '2\.1' compose.yaml) $(VERSION=9.9 docker compose build --print 2>/dev/null | jq -r '.target.api.args.VERSION')"
    expect: 0 9.9
  - name: The build section sets target, tags, labels and shm_size
    run: cd /home/learner/lab/cbk/shop && docker compose config --format json | jq -c '.services.api | [.image, .build.target, .build.tags, .build.labels, .build.shm_size]'
    expect: '["lab/shop-api:prod","prod",["lab/shop-api:latest"],{"com.example.team":"shop"},"268435456"]'
solution: |
  cd /home/learner/lab/cbk/shop
  cat > compose.yaml <<'EOF'
  services:
    api:
      image: lab/shop-api:prod
      build:
        context: .
        target: prod
        args:
          VERSION: ${VERSION}
        tags:
          - lab/shop-api:latest
        labels:
          com.example.team: shop
        shm_size: 256m
  EOF
  docker compose build
  cd ~
```

```exercise
id: inline-dollar
title: Let the build argument reach the inline Dockerfile
prompt: |
  In `~/lab/cbk/inline`, the service **hello** builds from `dockerfile_inline` and passes `GREETING: hi` as a build argument. `docker compose run --rm hello` should print `greeting: hi`, but it prints `greeting: `, and every command warns that `GREETING` is not set. Fix `compose.yaml` so that the Dockerfile reads the build argument. Keep `image`, `args` and the Dockerfile inline.
file: /home/learner/lab/cbk/inline/compose.yaml
lang: yaml
starter: |
  services:
    hello:
      image: lab/inline-hello
      build:
        dockerfile_inline: |
          FROM busybox:1.37
          ARG GREETING=hello
          RUN echo "greeting: ${GREETING}" > /msg
          CMD ["cat", "/msg"]
        args:
          GREETING: hi
before: |
  docker rmi -f lab/inline-hello >/dev/null 2>&1
  mkdir -p /home/learner/lab/cbk/inline
checks:
  - name: Compose no longer warns about GREETING
    run: 'cd /home/learner/lab/cbk/inline && docker compose config -q 2>&1; echo "exit $?"'
    expect: exit 0
  - name: "The image prints `greeting: hi`"
    run: cd /home/learner/lab/cbk/inline && docker compose build -q >/dev/null 2>&1 && docker compose run --rm -q hello
    expect: 'greeting: hi'
  - name: The greeting comes from the build argument
    run: 'cd /home/learner/lab/cbk/inline && docker compose build -q --build-arg GREETING=hey >/dev/null 2>&1 && docker compose run --rm -q hello; docker compose build -q >/dev/null 2>&1'
    expect: 'greeting: hey'
  - name: image, args and dockerfile_inline are kept
    run: cd /home/learner/lab/cbk/inline && docker compose config --format json | jq -c '[.services.hello.image, .services.hello.build.args, (.services.hello.build | has("dockerfile_inline"))]'
    expect: '["lab/inline-hello",{"GREETING":"hi"},true]'
solution: |
  services:
    hello:
      image: lab/inline-hello
      build:
        dockerfile_inline: |
          FROM busybox:1.37
          ARG GREETING=hello
          RUN echo "greeting: $${GREETING}" > /msg
          CMD ["cat", "/msg"]
        args:
          GREETING: hi
```

```mistakes Common mistakes
- **Giving a built image the name of an image you pull.** `image: busybox:1.36` with `build` replaces `busybox:1.36` on the machine, for every project. Built images need names of their own.
- **Expecting `up` to build a service that has `image` and `build`.** It uses a local image, then tries the registry, and builds only when both fail. Use `up --build` or `pull_policy: build`.
- **Putting an image label under the service's `labels`.** Those go on the container. Image labels go under `build.labels`.
- **Writing `$` in `dockerfile_inline`.** Compose fills it in first, with a warning and an empty string for an unknown name. Write `$$` for the Dockerfile's and the shell's `$`.
- **Expecting `args` to override `--build-arg` or the shell.** `--build-arg` wins over `args`, and an argument with no value takes the shell's value first, then `.env`'s.
- **Putting secrets in `args`.** Every argument used by a `RUN` step is in `docker image history`. Use build secrets.
- **Expecting a proxy argument to rebuild a cached step.** Proxy arguments are left out of the cache key; declare `ARG HTTP_PROXY` if the step depends on it.
- **Setting `network` to a network name.** BuildKit accepts only `default`, `none` and `host`, and a build never joins the project's networks.
- **Confusing `pull` and `pull_policy`.** `pull` refreshes the images in `FROM`; `pull_policy` is about the service's `image`. `no_cache` refreshes neither.
- **Trusting `COMPOSE_BAKE` or `plugins.compose.build`.** Compose v5.5.1 ignores both. Only `DOCKER_BUILDKIT=0` or a missing Buildx selects the classic builder.
- **Expecting one `down --rmi all` to remove every tag.** It removes one name per image; remove the others with `docker rmi`.
```
