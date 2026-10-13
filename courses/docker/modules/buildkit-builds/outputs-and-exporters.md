---
id: outputs-and-exporters
title: Build outputs and exporters
summary: "A build does not have to end as an image in your image store. BuildKit can push the result straight to a registry, write an OCI or `docker load` archive, write the result's files into a folder or a tar file, or keep it only in the build cache. This lesson runs every exporter and nearly every option on a real builder: names, compression and levels, which layers get compressed again, media types, attestation manifests, annotations, pushing by digest, insecure registries, platform folders and several outputs at once. It also marks where the docs and the tools disagree."
minutes: 60
objectives:
  - Name the seven exporters, what each writes, and the shorthand flags that pick one for you
  - Read the export step of a build line by line, and give an image one name, several names, or none
  - Choose a compression and level, and predict which layers a build really compresses again
  - Control media types and attestation manifests, and know which defaults the docs get wrong
  - Put annotations on the manifest, the index, their descriptors or one platform, and keep them by pushing
  - Push by digest, push to a registry without TLS, and skip the image store
  - Export files, OCI layouts and `docker load` archives, for one platform or several, and send one build to several outputs
sources:
  - title: Exporters overview
    url: https://docs.docker.com/build/exporters/
  - title: Image and registry exporters
    url: https://docs.docker.com/build/exporters/image-registry/
  - title: Local and tar exporters
    url: https://docs.docker.com/build/exporters/local-tar/
  - title: OCI and Docker exporters
    url: https://docs.docker.com/build/exporters/oci-docker/
  - title: Annotations
    url: https://docs.docker.com/build/metadata/annotations/
resources:
  - title: "docker buildx build: --output"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#output
    kind: reference
    note: "The `--output` flag's CSV syntax and the shorthands `-o out`, `-o -`, `--load` and `--push`."
  - title: "BuildKit README: output"
    url: https://github.com/moby/buildkit/blob/v0.33.0/README.md#output
    kind: reference
    note: "The exporters from BuildKit's side, with every key each one takes."
  - title: "Buildx: build/opt.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/build/opt.go
    kind: reference
    note: "Which exporter a build gets when you name none, how `docker` becomes `image` on the `docker` driver, and what `registry` expands to."
  - title: "BuildKit: exporter/containerimage/export.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/exporter/containerimage/export.go
    kind: reference
    note: "`DefaultOCITypes` and `DefaultOCIArtifact`: why OCI media types and OCI artifact attestations are the real defaults."
  - title: "BuildKit: solver/llbsolver/compat/compat.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/solver/llbsolver/compat/compat.go
    kind: reference
    note: "The compatibility versions 10, 20 and 30, and which BuildKit release each one stands for."
  - title: "klauspost/compress: zstd EncoderLevelFromZstd"
    url: https://github.com/klauspost/compress/blob/v1.19.2/zstd/encoder_options.go
    kind: reference
    note: "How a zstd level from 0 to 22 becomes one of four encoder speeds, which is not what the docs' table says."
  - title: "OCI image layout specification"
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
    kind: spec
    note: "What the oci exporter writes: `oci-layout`, `index.json` and `blobs/`."
  - title: "eStargz"
    url: https://github.com/containerd/stargz-snapshotter/blob/main/docs/estargz.md
    kind: docs
    note: "The gzip-compatible layer format that the `estargz` compression writes, and the lazy pulling it is for."
---

## Where a build result can go

Every build ends with an **exporter**, which decides what happens to the result. You have used one all along without naming it: with the default `docker` driver, the image lands in the image store. There are seven:

| Exporter | Writes | Picked for you by |
| --- | --- | --- |
| `image` | an image in the builder's image store, pushed too with `push=true` | the `docker` driver's default |
| `registry` | an image pushed to a registry: `image` with `push=true` | `--push` |
| `docker` | a `docker load` tarball, or the image loaded into Docker | `--load` |
| `oci` | an OCI image layout, as a tar file or a folder | |
| `local` | the result's files, in a folder | `-o out` |
| `tar` | the result's files, in a tar file | `-o -`, `-o out.tar` is **not** one |
| `cacheonly` | nothing; the result stays in the build cache | a `docker-container` builder's default |

```diagram exporters
```

The flag behind all of them is `--output`, or `-o`, and its value is a comma-separated list of `key=value` pairs that starts with `type=`. The help shows its simplest form:

```console runnable
$ docker buildx build --help | grep -A1 -E "^ +-o, --output"
  -o, --output stringArray            Output destination (format:
                                      "type=local,dest=path")
```

`stringArray` means you can give it more than once. The two shorthands spell out what they stand for (from the help):

```text
      --load                          Shorthand for "--output=type=docker"
      --push                          Shorthand for
                                      "--output=type=registry,unpack=false"
```

## The lab

Everything below runs in `~/lab/ex` on the lab node, with a registry on port 5000 (`docker run -d --name registry -p 5000:5000 registry:3`). The Dockerfile makes one big, very compressible layer: 400,000 lines of numbers.

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS gen
RUN seq 1 400000 > /numbers.txt

FROM alpine:3.22
COPY --from=gen /numbers.txt /numbers.txt
```

The final image has two layers: alpine's own layer, pulled from Docker Hub as a gzip blob, and the layer the `COPY` adds. A small script prints each layer of an image in the registry:

```console runnable
$ cat lay.sh
# print each layer of an image: media type without its common prefix, size in bytes, short digest
crane manifest --insecure "$1" | jq -r '.layers[] | "\(.mediaType | sub("application/vnd.oci.image.layer.v1."; "")) \(.size) \(.digest[7:19])"'
```

- `crane manifest --insecure` fetches the manifest over plain HTTP, which the local registry needs.
- `.layers[]` walks the layer descriptors, and `sub(...)` cuts `application/vnd.oci.image.layer.v1.` off the media type, leaving `tar`, `tar+gzip` or `tar+zstd`.
- `.digest[7:19]` is the 12 characters after `sha256:`.

Some options only work on a builder that runs BuildKit in a container, so the lab also has one of those. `network=host` puts the BuildKit container on the node's network, so `localhost:5000` inside it is the lab registry and not the BuildKit container itself:

```console runnable
$ docker buildx create --name exb --driver docker-container --driver-opt network=host --bootstrap 2>&1 | tail -n 2
#1 DONE 2.9s
exb
```

`--bootstrap` starts the builder now instead of at its first build. Commands without `--builder exb` use the default builder, which has the `docker` driver.

## The export step, line by line

With `--progress=plain`, the exporter is the last step of the build. Here is the whole of it for a plain `-t` build on the default builder:

```console runnable
$ docker buildx build --progress=plain -t ex/app:1 . 2>&1 | sed -n "/exporting to image/,/DONE/p"
#7 exporting to image
#7 exporting layers
#7 exporting layers 0.3s done
#7 exporting manifest sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 0.0s done
#7 exporting config sha256:d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3 0.0s done
#7 exporting attestation manifest sha256:3a2732d0cc4ce65e4078914d3448d1756ccacb18735a5d9091a3a387ff75f87a
#7 exporting attestation manifest sha256:3a2732d0cc4ce65e4078914d3448d1756ccacb18735a5d9091a3a387ff75f87a 0.1s done
#7 exporting manifest list sha256:1a9b2a4be8d042f81907184f925ff614e0c05d17420f840d664b11334eb9ab6a
#7 exporting manifest list sha256:1a9b2a4be8d042f81907184f925ff614e0c05d17420f840d664b11334eb9ab6a 0.1s done
#7 naming to docker.io/ex/app:1 done
#7 unpacking to docker.io/ex/app:1 0.1s done
#7 DONE 0.8s
```

- `exporting to image` names the exporter: `image`, the default on the `docker` driver.
- `exporting layers` turns each layer into a compressed blob, gzip unless you ask for another. This was the first export of the numbers layer, so it was compressed here, in 0.3 seconds.
- `exporting manifest ee30c4ba…` writes the image manifest, the JSON that lists the config and the two layers.
- `exporting config d8c93772…` writes the image config: the environment, the command, the history.
- `exporting attestation manifest 3a2732d0…` writes the provenance attestation that Buildx asks for by default (`--provenance=mode=min`), as a manifest of its own.
- `exporting manifest list 1a9b2a4b…` writes the index that points at both. This is what the name will point at.
- `naming to docker.io/ex/app:1` stores the name. A name without a registry host means Docker Hub, so it is written out in full.
- `unpacking to` extracts the layers into a snapshot, ready for `docker run`.

That last line disagrees with the docs' table, which gives `unpack` a default of `false` (from the docs). On the `docker` driver the Engine's own exporter unpacks by default; the reproducible builds lesson of this module hits a case where that matters, and `unpack=false` below turns it off.

The first line disagrees with the docs too. They say that without an output Buildx uses `cacheonly`, "Except if you build using the `docker` driver, in which case you use the `docker` exporter" (from the docs). The step says `image`, and Buildx's source says why (from the source, `build/opt.go`):

```go
	case 0:
		if !noDefaultLoad() && opt.CallFunc == nil {
			if nodeDriver.IsMobyDriver() {
				// backwards compat for docker driver only:
				// this ensures the build results in a docker image.
				opt.Exports = []client.ExportEntry{{Type: "image", Attrs: map[string]string{}}}
			} else if nodeDriver.Features(ctx)[driver.DefaultLoad] {
				opt.Exports = []client.ExportEntry{{Type: "docker", Attrs: map[string]string{}}}
			}
		}
```

- `case 0` is a build with no output at all.
- On the `docker` driver ("moby"), the output becomes `image`.
- On any other driver it becomes `docker`, a load, only if the builder was created with `default-load=true`; otherwise nothing is added, which is the `cacheonly` behavior the end of this lesson shows.
- `noDefaultLoad()` is `BUILDX_NO_DEFAULT_LOAD`, which switches both off, as the build tool variables lesson of this module showed.

## Push while building

`--push` builds and pushes in one step. The name must start with the registry's host:

```console runnable
$ docker buildx build --progress=plain -t localhost:5000/ex/app:1 --push . 2>&1 | sed -n "/exporting to image/,/DONE/p"
#7 exporting to image
#7 exporting layers done
#7 exporting manifest sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
#7 exporting config sha256:d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3 done
#7 exporting attestation manifest sha256:625ed57485090301ec6e45f59149f6bfc4d2785c6873d31e42ccdf602d711480 done
#7 exporting manifest list sha256:6ee8343e7f963f3838e674d18f2b8cd3939979851d4d41996d0fa1f6a00c9f93 done
#7 naming to localhost:5000/ex/app:1 done
#7 pushing layers 0.1s done
#7 pushing manifest for localhost:5000/ex/app:1@sha256:6ee8343e7f963f3838e674d18f2b8cd3939979851d4d41996d0fa1f6a00c9f93
#7 pushing manifest for localhost:5000/ex/app:1@sha256:6ee8343e7f963f3838e674d18f2b8cd3939979851d4d41996d0fa1f6a00c9f93 0.1s done
#7 DONE 0.2s
$ crane ls --insecure localhost:5000/ex/app
1
$ docker image ls localhost:5000/ex/app --format "{{.Repository}}:{{.Tag}} {{.ID}}"
localhost:5000/ex/app:1 6ee8343e7f96
```

- `exporting layers done` took no time: the blobs from the build before are reused.
- The image manifest is `ee30c4ba…` again, byte for byte. The attestation manifest and so the index are new (`625ed574…`, `6ee8343e…`), because the provenance records details of each build run; the reproducible builds lesson of this module takes that apart.
- `pushing layers` and `pushing manifest` send the blobs, then the index under the tag `1`.
- On the `docker` driver the image also stays in the image store, and its ID `6ee8343e7f96` is the start of the index's digest.

The docs describe the same thing three ways: "Under the hood, this uses the `image` exporter, and sets the `push` parameter" (from the docs), `--output type=image,name=<registry>/<image>,push=true`, and `--output type=registry,name=<registry>/<image>`, which "does the same thing" (from the docs).

## Names: one, several, or which one wins

`name` takes several names, but the `--output` value is itself comma-separated, so the list must be quoted **inside** the value. The docs' form (from the docs), with the lab registry:

```console runnable
$ docker buildx build -q --provenance=false --output 'type=image,"name=localhost:5000/ex/app:1.0,localhost:5000/ex/app:latest",push=true' .
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ crane ls --insecure localhost:5000/ex/app
1
1.0
latest
```

The single quotes are for the shell; the double quotes are for the CSV parser, which then reads `"name=…,…"` as one field. Leave them out and the second name becomes a field of its own, which has no `=`:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/app:1.0,localhost:5000/ex/app:latest,push=true . 2>&1 | tail -1
ERROR: invalid value localhost:5000/ex/app:latest
```

The other way is to repeat `-t`. But `-t` and `name=` do not add up: when both are given, the tags win and `name=` is dropped without a word:

```console runnable
$ docker buildx build --progress=plain --provenance=false -t localhost:5000/ex/tagged:2 --output type=image,name=localhost:5000/ex/named:2,push=true . 2>&1 | grep -E "^#[0-9]+ (naming|pushing manifest)"
#7 naming to localhost:5000/ex/tagged:2 done
#7 pushing manifest for localhost:5000/ex/tagged:2@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 0.0s done
$ crane ls --insecure localhost:5000/ex/tagged; crane ls --insecure localhost:5000/ex/named
2
Error: reading tags for localhost:5000/ex/named: GET http://localhost:5000/v2/ex/named/tags/list?n=1000: NAME_UNKNOWN: repository name not known to registry; map[name:ex/named]
```

Unknown keys are dropped just as quietly. `bogus=1` builds fine, and so does the `tag=` that the docs' "Multiple exporters" example uses, until the push finds it has no name:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=ex/bogus:1,bogus=1 . 2>&1 | tail -1
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ docker buildx build -q --provenance=false --output type=registry,tag=localhost:5000/ex/tagparam:1 . 2>&1 | tail -1
ERROR: failed to build: tag is needed when pushing to registry
```

The key is `name`. A typo in any other key, such as `compresion=zstd`, gives no error at all, only an image without the option.

```quiz
id: quoted-names
question: "Why does `--output type=image,name=reg/app:1,reg/app:latest` fail with `invalid value reg/app:latest`?"
options:
  - "`name` takes only one name"
  - text: "The `--output` value is split on commas, so `reg/app:latest` becomes a field without `=`; the whole `\"name=…,…\"` field must be in double quotes"
    correct: true
  - "`latest` is reserved"
  - "Two names need `push=true`"
explain: "The docs' form is `--output 'type=image,\"name=a:1,a:latest\",push=true'`: single quotes for the shell, double quotes for the CSV parser. Repeating `-t` also works."
```

```quiz
id: tag-wins
question: "What does `docker buildx build -t reg/a:2 --output type=image,name=reg/b:2,push=true .` push?"
options:
  - Both `reg/a:2` and `reg/b:2`
  - text: "Only `reg/a:2`; the tags replace `name=` without a warning"
    correct: true
  - "Only `reg/b:2`"
  - Nothing; it is an error
explain: "Buildx fills the exporter's name from `-t` when tags are given, so `name=reg/b:2` is dropped."
```

## Compression and levels

`compression` picks the algorithm for the layers the exporter writes: `uncompressed`, `gzip` (the default), `estargz` or `zstd`. `compression-level` picks how hard it tries: "0-9 for `gzip` and `estargz`" and "0-22 for `zstd`" (from the docs). To see what each setting really does, this script builds once per setting on `exb`, with the build cache emptied first so the layer is always compressed from scratch (the next section shows why that matters):

```console runnable
$ cat levels.sh
# one build per setting, each with an empty cache, printing the layer this Dockerfile adds
for c in uncompressed gzip,compression-level=0 gzip,compression-level=1 gzip gzip,compression-level=9 \
         zstd,compression-level=2 zstd,compression-level=3 zstd zstd,compression-level=5 \
         zstd,compression-level=6 zstd,compression-level=9 zstd,compression-level=10 \
         zstd,compression-level=22 estargz; do
  docker buildx prune --builder exb -af >/dev/null
  tag=$(echo "$c" | tr ',=' '--')
  docker buildx build --builder exb -q --provenance=false \
    --output type=image,name=localhost:5000/ex/c:$tag,push=true,compression=$c . >/dev/null 2>&1
  printf '%-26s %s\n' "$c" "$(sh lay.sh localhost:5000/ex/c:$tag | tail -1)"
done
$ sh levels.sh
uncompressed               tar 2690560 e0b12ac9a75a
gzip,compression-level=0   tar+gzip 2690793 84491cce8871
gzip,compression-level=1   tar+gzip 928586 434c7b578671
gzip                       tar+gzip 844386 864cbca66e54
gzip,compression-level=9   tar+gzip 844384 fab6f79590a3
zstd,compression-level=2   tar+zstd 686011 95fb55643a2b
zstd,compression-level=3   tar+zstd 116720 3b494daa72d7
zstd                       tar+zstd 116720 2e26e8c3d8fe
zstd,compression-level=5   tar+zstd 116721 7dc26bbe84d7
zstd,compression-level=6   tar+zstd 186259 42fd35f78185
zstd,compression-level=9   tar+zstd 186259 d8ff32bdd5aa
zstd,compression-level=10  tar+zstd 247030 5826d75e38db
zstd,compression-level=22  tar+zstd 247013 f26e3a7838f7
estargz                    tar+gzip 844707 7662e42e99f9
```

- `c` is one setting at a time, and `compression=$c` puts it into the `--output` value, so `gzip,compression-level=9` becomes `compression=gzip,compression-level=9`.
- `tr ',=' '--'` turns the setting into a tag, such as `gzip-compression-level-9`.
- `tail -1` keeps the last layer, the one the `COPY` added.

**Uncompressed**, the layer is a 2,690,560-byte tar: the 2,688,895-byte file plus a tar header and padding. The gzip blob unpacks to exactly that tar:

```console runnable
$ crane blob --insecure localhost:5000/ex/c@$(crane manifest --insecure localhost:5000/ex/c:gzip | jq -r ".layers[1].digest") | gunzip | wc -c
2690560
$ crane blob --insecure localhost:5000/ex/c@$(crane manifest --insecure localhost:5000/ex/c:gzip | jq -r ".layers[1].digest") | gunzip | tar -tvf -
-rw-r--r-- 0/0   2688895 2026-09-29 16:45:26 numbers.txt
```

**gzip** uses Go's `compress/gzip` package (from the docs). BuildKit passes the level straight through, and uses the package's default when you give none (from the source, `util/compression/gzip.go`):

```go
func gzipWriter(comp Config) func(io.Writer) (io.WriteCloser, error) {
	return func(dest io.Writer) (io.WriteCloser, error) {
		level := gzip.DefaultCompression
		if comp.Level != nil {
			level = *comp.Level
		}
		return gzip.NewWriterLevel(dest, level)
	}
}
```

Level 0 is Go's `NoCompression`: the data is stored as it is, and the gzip framing makes the blob 233 bytes **bigger** than the tar. Level 1 is fast and 928,586 bytes. The default is `gzip.DefaultCompression`, which Go treats as level 6, and it is already as small as level 9 here.

**zstd** uses the `klauspost/compress/zstd` package (from the docs), which does not have 23 levels. BuildKit hands your level to a function that picks one of four encoder speeds (from the source, `util/compression/zstd.go`):

```go
opts = append(opts, zstd.WithEncoderLevel(zstd.EncoderLevelFromZstd(*comp.Level)))
```

and that function, in klauspost/compress v1.19.2 (from the source, `zstd/encoder_options.go`):

```go
// EncoderLevelFromZstd will return an encoder level that closest matches the compression
// ratio of a specific zstd compression level.
// Many input values will provide the same compression level.
func EncoderLevelFromZstd(level int) EncoderLevel {
	switch {
	case level < 3:
		return SpeedFastest
	case level >= 3 && level < 6:
		return SpeedDefault
	case level >= 6 && level < 10:
		return SpeedBetterCompression
	default:
		return SpeedBestCompression
	}
}
```

So 0 to 2 is the fastest speed, 3 to 5 the default, 6 to 9 better and 10 to 22 best, and the sizes above fall into exactly those four groups. The docs' table draws the lines elsewhere: "0-2 Fastest", "3-6 (default)", "7-8 Better", "9-22 Best", and it adds that "setting `compression-level=5` and `compression-level=6` produces the same compression output, since both map to the "Default" internal level" (from the docs). In the run above, 5 gave 116,721 bytes and 6 gave 186,259, and 9 landed with 6, not with 22.

The run also shows that a higher level is not always smaller. This file is one long, regular pattern, and the default speed happened to find it best: 116,720 bytes against 247,013 at level 22. alpine's layer, which is mostly binaries, behaves the way you would expect. This script does the same for that layer; `force-compression=true` is what makes BuildKit compress it at all, as the next section explains:

```console runnable
$ cat base.sh
# the same, forcing the base image's layer to be compressed again, printing that layer
for c in zstd,compression-level=0 zstd zstd,compression-level=6 zstd,compression-level=10 \
         gzip,compression-level=1 gzip,compression-level=9; do
  docker buildx prune --builder exb -af >/dev/null
  tag=$(echo "$c" | tr ',=' '--')
  docker buildx build --builder exb -q --provenance=false \
    --output type=image,name=localhost:5000/ex/p:$tag,push=true,compression=$c,force-compression=true . >/dev/null 2>&1
  printf '%-26s %s\n' "$c" "$(sh lay.sh localhost:5000/ex/p:$tag | head -1)"
done
$ sh base.sh
zstd,compression-level=0   tar+zstd 4350551 3a0bb90b5084
zstd                       tar+zstd 4181858 dcc077c10d5d
zstd,compression-level=6   tar+zstd 4108293 4693c435eee0
zstd,compression-level=10  tar+zstd 3883364 36b1d86b234b
gzip,compression-level=1   tar+gzip 4123084 16fc4f52163f
gzip,compression-level=9   tar+gzip 4123084 16fc4f52163f
```

For binaries, each zstd speed is smaller than the one before. Measure on your own layers before you pick a level. The two gzip lines are the same blob, `16fc4f52163f`, and the next section explains why.

**estargz** writes a gzip layer (`tar+gzip`) that ordinary clients pull like any other, plus a table of contents that lets a stargz snapshotter start a container before the whole layer is downloaded. The table is why the blob is a little bigger than plain gzip, and why the manifest carries two extra annotations for the layer:

```console runnable
$ crane manifest --insecure localhost:5000/ex/c:estargz | jq ".layers[1].annotations"
{
  "containerd.io/snapshot/stargz/toc.digest": "sha256:abf104998a00b62eb8ae74e999dc3fe548305b07f5f45e7b74b79d7c2bcd8914",
  "io.containers.estargz.uncompressed-size": "2692608"
}
```

The uncompressed size is 2,692,608, not 2,690,560: the table of contents is itself a file inside the layer's tar.

```quiz
id: zstd-levels
question: "Which two `compression=zstd` levels give the same output, according to the source and the measurements?"
options:
  - "5 and 6, as the docs say"
  - text: "6 and 9: both map to `SpeedBetterCompression`"
    correct: true
  - "9 and 22"
  - "Every level gives different output"
explain: "`EncoderLevelFromZstd` maps below 3 to fastest, 3 to 5 to default, 6 to 9 to better and 10 and above to best. The docs' table puts 6 with the default and 9 with best."
```

## Which layers are compressed again

`compression=zstd` does not mean every layer in the image will be zstd. On `exb`, with an empty cache:

```console runnable
$ docker buildx prune --builder exb -af >/dev/null
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=localhost:5000/ex/r:gzip,push=true . >/dev/null; sh lay.sh localhost:5000/ex/r:gzip
tar+gzip 4123084 16fc4f52163f
tar+gzip 844384 e7df8e8d2cfd
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=localhost:5000/ex/r:zstd,push=true,compression=zstd . >/dev/null; sh lay.sh localhost:5000/ex/r:zstd
tar+gzip 4123084 16fc4f52163f
tar+gzip 844384 e7df8e8d2cfd
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=localhost:5000/ex/r:force,push=true,compression=zstd,force-compression=true . >/dev/null; sh lay.sh localhost:5000/ex/r:force
tar+zstd 4181858 dcc077c10d5d
tar+zstd 116720 31397ebfdf16
```

1. The first build compresses the new layer with gzip. alpine's layer is `16fc4f52163f`, the exact blob pulled from Docker Hub.
2. The second asks for zstd and gets **the same two gzip blobs**. Both layers already had a blob, and the exporter used it.
3. The third adds `force-compression=true`, and both layers are compressed again with zstd.

The docs describe the third case: "Use the `force-compression=true` option to force re-compressing layers imported from a previous image, if the requested compression algorithm is different from the previous compression algorithm" (from the docs). The last words matter: in `base.sh` above, `gzip` with `force-compression=true` at levels 1 and 9 left alpine's gzip blob alone, because the algorithm was the same.

The same rule works in the other direction, and it also ignores levels. Starting from an empty cache again:

```console runnable
$ docker buildx prune --builder exb -af >/dev/null
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=localhost:5000/ex/k:ten,push=true,compression=zstd,compression-level=10,force-compression=true . >/dev/null; sh lay.sh localhost:5000/ex/k:ten
tar+zstd 3883364 36b1d86b234b
tar+zstd 247012 3c378ca72b45
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=localhost:5000/ex/k:three,push=true,compression=zstd,compression-level=3,force-compression=true . >/dev/null; sh lay.sh localhost:5000/ex/k:three
tar+zstd 3883364 36b1d86b234b
tar+zstd 247012 3c378ca72b45
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=localhost:5000/ex/k:gzip,push=true . >/dev/null; sh lay.sh localhost:5000/ex/k:gzip
tar+gzip 4123084 16fc4f52163f
tar+zstd 247012 3c378ca72b45
```

- Level 3 after level 10 got the level-10 blobs back. A zstd blob existed, so it was used at whatever level it had.
- A plain build afterwards, with no compression options, made a **mixed** image. alpine's layer had both its original gzip blob and the zstd one, and gzip was asked for, so it got gzip. The new layer had only the zstd blob, and without `force-compression` that was used. A client too old for zstd cannot pull this image.

So, for each layer, the exporter first looks for a blob of the type you asked for, made at any level; then, without `force-compression`, for a blob of any type; and only when neither exists does it compress:

```diagram layer-compression
```

To get a level or an algorithm you can rely on, empty the builder's cache first (`docker buildx prune --builder <name> -af`), or build with `--no-cache`, which makes new layers but still reuses the base image's blobs.

The default builder follows the same rule. Its cache has had gzip blobs for both layers since the first build of this lesson:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/r:engine,push=true,compression=zstd . >/dev/null; sh lay.sh localhost:5000/ex/r:engine
tar+gzip 4123084 16fc4f52163f
tar+gzip 844384 da76e50b0455
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/dz:1,push=true,compression=zstd,force-compression=true . >/dev/null; sh lay.sh localhost:5000/ex/dz:1
tar+zstd 4181858 dcc077c10d5d
tar+zstd 116720 ca2d467b8c20
$ docker image rm localhost:5000/ex/dz:1 >/dev/null 2>&1; docker run --rm --pull always localhost:5000/ex/dz:1 wc -l /numbers.txt 2>&1 | tail -1
400000 /numbers.txt
```

The zstd image pulls and runs on this Engine. Docker Engine 23 and later pull zstd layers; older clients and some other tools do not, which is the reason gzip stays the default.

```quiz
id: mixed-layers
question: "A builder's cache holds zstd blobs from an earlier `compression=zstd,force-compression=true` build. You run a plain build with `--push` and no compression options. What can the pushed image contain?"
options:
  - Only gzip layers, because gzip is the default
  - text: "zstd blobs for the layers that only had zstd blobs, next to gzip blobs for the others"
    correct: true
  - Only zstd layers
  - Uncompressed layers
explain: "Without `force-compression`, the exporter reuses whatever blob a layer has. The lab's image `ex/k:gzip` came out gzip for alpine's layer and zstd for the new one."
```

```quiz
id: force-same
question: "alpine's layer arrives as gzip. You build with `compression=gzip,compression-level=1,force-compression=true`. What happens to that layer?"
options:
  - It is compressed again at level 1
  - text: "Nothing: `force-compression` only acts when the algorithm differs, so the pulled gzip blob is kept"
    correct: true
  - It becomes uncompressed
  - The build fails
explain: "In `base.sh`, gzip levels 1 and 9 with `force-compression=true` both gave alpine's original blob, `16fc4f52163f`."
```

## Media types and attestation manifests

The docs' tables give `oci-mediatypes` a default of `false` for the `image` exporter, and the overview says the exporters "support both Docker media types (default) and OCI media types" (from the docs). Every image in this lesson so far has OCI media types:

```console runnable
$ crane manifest --insecure localhost:5000/ex/app:1 | jq -r .mediaType
application/vnd.oci.image.index.v1+json
$ crane manifest --insecure --platform linux/arm64 localhost:5000/ex/app:1 | jq -r ".layers[].mediaType"
application/vnd.oci.image.layer.v1.tar+gzip
application/vnd.oci.image.layer.v1.tar+gzip
```

`--platform linux/arm64` makes crane follow the index to that platform's manifest. The source explains the default (from the source, `exporter/containerimage/export.go`):

```go
// DefaultOCITypes returns the default media type behavior for image exports.
func DefaultOCITypes(compatibilityVersion int, src *exporter.Source) bool {
	if compatibilityVersion >= compat.CompatibilityVersion031 {
		return true
	}
	return len(src.Attestations) > 0
}

// DefaultOCIArtifact returns the default attestation manifest format.
func DefaultOCIArtifact(compatibilityVersion int, opts *ImageCommitOpts) bool {
	return compatibilityVersion >= compat.CompatibilityVersion031 && opts.OCITypesEnabled()
}
```

and the versions (from the source, `solver/llbsolver/compat/compat.go`):

```go
const (
	CompatibilityVersion013     = 10
	CompatibilityVersion015     = 20
	CompatibilityVersion031     = 30
	CompatibilityVersionCurrent = CompatibilityVersion031
)
```

Builds run at compatibility version 30, which is BuildKit v0.31's behavior; the provenance of every build records it as `"compatibilityVersion": 30`. At 30, OCI media types are on unless you turn them off, and so are OCI artifact attestations.

Turning OCI media types off fails while there is an attestation, because Docker media types have no way to express one:

```console runnable
$ docker buildx build -q --output type=image,name=localhost:5000/ex/m:docker,push=true,oci-mediatypes=false . 2>&1 | tail -1
ERROR: failed to build: failed to solve: cannot export attestations with "oci-mediatypes=false"
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/m:docker,push=true,oci-mediatypes=false . >/dev/null; crane manifest --insecure localhost:5000/ex/m:docker | jq -c "{mediaType, config: .config.mediaType, layer: .layers[1].mediaType}"
{"mediaType":"application/vnd.docker.distribution.manifest.v2+json","config":"application/vnd.docker.container.image.v1+json","layer":"application/vnd.docker.image.rootfs.diff.tar.gzip"}
```

With `--provenance=false` there is nothing to attest, and the image comes out with Docker's v2 media types, which some old registries and tools still need.

`oci-artifact` decides the shape of the attestation manifest. The same build with it off and with the default, then each attestation manifest:

```console runnable
$ docker buildx build --builder exb -q --provenance=mode=min --output type=image,name=localhost:5000/ex/art:old,push=true,oci-artifact=false . >/dev/null
$ a=$(crane manifest --insecure localhost:5000/ex/art:old | jq -r ".manifests[] | select(.annotations[\"vnd.docker.reference.type\"]) | .digest"); crane manifest --insecure localhost:5000/ex/art@$a | jq "{artifactType, config: .config.mediaType, subject, layers: [.layers[] | {mediaType, annotations}]}"
{
  "artifactType": null,
  "config": "application/vnd.oci.image.config.v1+json",
  "subject": null,
  "layers": [
    {
      "mediaType": "application/vnd.in-toto+json",
      "annotations": {
        "in-toto.io/predicate-type": "https://slsa.dev/provenance/v1"
      }
    }
  ]
}
$ a=$(crane manifest --insecure localhost:5000/ex/art:artifact | jq -r ".manifests[] | select(.annotations[\"vnd.docker.reference.type\"]) | .digest"); crane manifest --insecure localhost:5000/ex/art@$a | jq "{artifactType, config: .config.mediaType, subject, layers: [.layers[] | {mediaType, annotations}]}"
{
  "artifactType": "application/vnd.docker.attestation.manifest.v1+json",
  "config": "application/vnd.oci.empty.v1+json",
  "subject": {
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "digest": "sha256:bce50f65eaf5ffa54bf3c47d86fcd6fdb07877c7ea6e7dcd5d459f05b5bb9d73",
    "size": 891
  },
  "layers": [
    {
      "mediaType": "application/vnd.in-toto+json",
      "annotations": {
        "in-toto.io/predicate-type": "https://slsa.dev/provenance/v1"
      }
    }
  ]
}
```

(`ex/art:artifact` was built the same way with `oci-artifact=true`; leaving the option out gives the same manifest.)

- The `jq` filter `select(.annotations["vnd.docker.reference.type"])` finds the attestation's entry in the index.
- With `oci-artifact=false`, the attestation is dressed as an image: a normal image config, no `artifactType`, no `subject`.
- As an OCI artifact it has an `artifactType`, the empty config `application/vnd.oci.empty.v1+json`, and a `subject` naming the image manifest it describes. `subject` is the OCI 1.1 way to link an artifact to its image, which registries that implement the referrers API can list. The lab's `registry:3` (version 3.1.2) answers that endpoint with `404 page not found`, so here the index is still what links them.
- The layer, the provenance statement itself, is the same `application/vnd.in-toto+json` either way.

In the index, the attestation's entry has the platform `unknown/unknown` and two annotations that point it at the image, which is how `docker image ls` and pullers know to skip it:

```console runnable
$ crane manifest --insecure localhost:5000/ex/art:artifact | jq -c ".manifests[] | {mediaType, digest: .digest[7:19], platform, annotations}"
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"bce50f65eaf5","platform":{"architecture":"arm64","os":"linux"},"annotations":null}
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"d74446c29f7b","platform":{"architecture":"unknown","os":"unknown"},"annotations":{"vnd.docker.reference.digest":"sha256:bce50f65eaf5ffa54bf3c47d86fcd6fdb07877c7ea6e7dcd5d459f05b5bb9d73","vnd.docker.reference.type":"attestation-manifest"}}
```

```quiz
id: oci-false
question: "`--output type=image,name=reg/app:1,push=true,oci-mediatypes=false` fails with `cannot export attestations with \"oci-mediatypes=false\"`. What makes it work?"
options:
  - "`oci-artifact=true`"
  - text: "`--provenance=false`, since the default provenance attestation needs OCI media types"
    correct: true
  - "`compression=gzip`"
  - "`store=false`"
explain: "Buildx adds a `mode=min` provenance attestation by default. Docker's v2 media types cannot carry it, so turn it off to get a Docker v2 manifest."
```

## Annotations

Annotations are key–value metadata on the parts of an OCI image. The docs draw the line against labels this way (from the docs):

- "Annotations describe OCI image components, such as manifests, indexes, and descriptors."
- "Labels describe Docker resources, such as images, containers, networks, and volumes."

A label lives in the image config, so a tool has to download the config to read it. An annotation sits in the manifest or the index, which a registry already has in hand. They are not attestations either: an attestation is a whole manifest of its own in the index, as the section before showed.

`annotation.<key>=<value>` in the `--output` value adds one to the image manifest; the `--annotation` flag does the same with `-t` and `--push`:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/ann:1,push=true,annotation.org.opencontainers.image.title=Numbers,annotation.org.opencontainers.image.version=1.0 . >/dev/null; crane manifest --insecure localhost:5000/ex/ann:1 | jq -c .annotations
{"org.opencontainers.image.title":"Numbers","org.opencontainers.image.version":"1.0"}
$ docker buildx build -q --provenance=false --annotation org.opencontainers.image.title=Numbers -t localhost:5000/ex/ann:2 --push . >/dev/null; crane manifest --insecure localhost:5000/ex/ann:2 | jq -c .annotations
{"org.opencontainers.image.title":"Numbers"}
```

The `org.opencontainers.image.*` keys are the ones the OCI image spec predefines, which tools such as Docker Scout read.

### Choosing the level

"By default, annotations are added to the image manifest" (from the docs). A prefix before the key picks another part (from the docs):

- `manifest`: annotates manifests.
- `index`: annotates the root index.
- `manifest-descriptor`: annotates manifest descriptors in the index.
- `index-descriptor`: annotates the index descriptor in the image layout.

One build with the same key at three levels, then the index and the image manifest it points at, read with `docker buildx imagetools inspect --raw`:

```console runnable
$ docker buildx build -q -t localhost:5000/ex/lv:1 --push --annotation "foo=plain" --annotation "index:foo=index" --annotation "manifest-descriptor:foo=descriptor" . >/dev/null
$ docker buildx imagetools inspect localhost:5000/ex/lv:1 --raw | jq "{annotations, manifests: [.manifests[] | {platform: \"\(.platform.os)/\(.platform.architecture)\", annotations}]}"
{
  "annotations": {
    "foo": "index"
  },
  "manifests": [
    {
      "platform": "linux/arm64",
      "annotations": {
        "foo": "descriptor"
      }
    },
    {
      "platform": "unknown/unknown",
      "annotations": {
        "vnd.docker.reference.digest": "sha256:600de3cff97657890bf345262f5048b41246f399d95cbd864c96b117e99b3532",
        "vnd.docker.reference.type": "attestation-manifest"
      }
    }
  ]
}
$ docker buildx imagetools inspect localhost:5000/ex/lv:1 --raw | jq -r ".manifests[0].digest" > lv.digest; docker buildx imagetools inspect localhost:5000/ex/lv@$(cat lv.digest) --raw | jq -c .annotations
{"foo":"plain"}
```

- `index:foo=index` is on the index itself, the object the tag points at.
- `manifest-descriptor:foo=descriptor` is on the index's **entry** for the linux/arm64 manifest, not on the manifest. A client can read it without fetching the manifest. The attestation's entry did not get it.
- `foo=plain`, with no prefix, is inside the linux/arm64 manifest.

Types can be combined with commas, and the `--output` value has its own spelling, `annotation-<type>.<key>`:

```console runnable
$ docker buildx build -q -t localhost:5000/ex/lv:2 --push --annotation "index,manifest:org.opencontainers.image.vendor=Acme" . >/dev/null; docker buildx imagetools inspect localhost:5000/ex/lv:2 --raw | jq -c .annotations; docker buildx imagetools inspect localhost:5000/ex/lv@$(docker buildx imagetools inspect localhost:5000/ex/lv:2 --raw | jq -r ".manifests[0].digest") --raw | jq -c .annotations
{"org.opencontainers.image.vendor":"Acme"}
{"org.opencontainers.image.vendor":"Acme"}
$ docker buildx build -q --output type=image,name=localhost:5000/ex/lv:3,push=true,annotation-index.foo=index,annotation-manifest-descriptor.foo=descriptor . >/dev/null; docker buildx imagetools inspect localhost:5000/ex/lv:3 --raw | jq -c "{index: .annotations, first: .manifests[0].annotations}"
{"index":{"foo":"index"},"first":{"foo":"descriptor"}}
```

Bake takes the same strings in a target's `annotations` attribute (from the docs):

```hcl
target "default" {
  output = ["type=registry"]
  annotations = ["foo=bar"]
}
```

and `docker buildx imagetools create --annotation` adds them to an index it makes, as in [[multi-platform-and-cache]].

A platform in square brackets limits an annotation to that platform's manifest. With the two-platform Dockerfile from the files section below:

```console runnable
$ cd /home/learner/lab/ex/plat && docker buildx build -q --platform linux/amd64,linux/arm64 -t localhost:5000/ex/lv:8 --push --annotation "manifest[linux/amd64]:foo=amd64-only" . >/dev/null; for p in linux/amd64 linux/arm64; do echo "$p $(crane manifest --insecure --platform $p localhost:5000/ex/lv:8 | jq -c .annotations)"; done
linux/amd64 {"foo":"amd64-only"}
linux/arm64 null
$ cd /home/learner/lab/ex && docker buildx build -q -t localhost:5000/ex/lv:9 --push --annotation "manifest[linux/amd64]:foo=amd64-only" . >/dev/null; crane manifest --insecure --platform linux/arm64 localhost:5000/ex/lv:9 | jq -c .annotations
null
```

The second build is for linux/arm64 only, so the qualifier matched nothing, and the annotation went nowhere without an error.

`index-descriptor` is for image layouts: it annotates the entry in the layout's own `index.json`, next to the name annotations the `oci` exporter writes (the section on OCI layouts below explains those). It needs an index to point at, so this build is for two platforms:

```console runnable
$ docker buildx build -q --platform linux/amd64,linux/arm64 --output type=oci,dest=lv7.tar,name=ex/lv:7 --annotation "index-descriptor:foo=layout" --annotation "index:foo=index" . ; tar -xOf lv7.tar index.json | jq -c ".manifests[0].annotations"
sha256:464113299ed28d9d5d39f5cc193ee5af54b3b262efdb2b00b05861d8888257bd
{"foo":"layout","io.containerd.image.name":"docker.io/ex/lv:7","org.opencontainers.image.created":"2026-09-29T17:09:58Z","org.opencontainers.image.ref.name":"7"}
$ d=$(tar -xOf lv7.tar index.json | jq -r ".manifests[0].digest[7:]"); tar -xOf lv7.tar blobs/sha256/$d | jq -c "{mediaType, annotations}"
{"mediaType":"application/vnd.oci.image.index.v1+json","annotations":{"foo":"index"}}
```

### When there is no index

"The build must produce the component that you specify, or else the build will fail" (from the docs). A single-platform image with no attestation is a bare manifest, with no index to annotate:

```console runnable
$ docker buildx build -q --output type=docker,dest=lv5.tar --annotation "index:foo=bar" . 2>&1 | tail -1
ERROR: failed to build: failed to solve: index annotations not supported for single platform export
$ docker buildx build -q --provenance=false -t localhost:5000/ex/lv:11 --push --annotation "index:foo=bar" . 2>&1 | tail -1; crane manifest --insecure localhost:5000/ex/lv:11 | jq -c "{mediaType, annotations}"
ERROR: failed to build: failed to solve: index annotations not supported for single platform export
Error: fetching manifest localhost:5000/ex/lv:11: GET http://localhost:5000/v2/ex/lv/manifests/11: MANIFEST_UNKNOWN: manifest unknown; unknown tag=11
$ docker buildx build -q --annotation "idx:foo=bar" -t ex/lv:6 . 2>&1 | tail -1
ERROR: failed to build: parse annotations: unknown annotation type "idx"
```

- The `docker` exporter has no index to write (the docs' first example of a failure).
- `--provenance=false` removes the attestation, and with it the index (the docs' second example). The push fails and the tag never appears.
- A misspelled type is an error, unlike a misspelled `--output` key.

### Not in the Engine's image store

The docs warn: "The Docker Engine image store doesn't support loading images with annotations. To build with annotations, make sure to push the image directly to a registry" (from the docs). In practice nothing fails; the annotations are simply not kept. Two builds that only go to the image store:

```console runnable
$ docker buildx build -q --provenance=false -t ex/lv:4 --annotation "index:foo=bar" . 2>&1 | tail -1
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ docker buildx build -q -t ex/ann:local --annotation "foo=bar" --annotation "index:foo=index" . >/dev/null; docker save ex/ann:local -o annlocal.tar; tar -xOf annlocal.tar index.json | jq -c ".manifests[0] | {mediaType, annotations}"
{"mediaType":"application/vnd.oci.image.index.v1+json","annotations":{"io.containerd.image.name":"docker.io/ex/ann:local","org.opencontainers.image.ref.name":"local"}}
$ d=$(tar -xOf annlocal.tar index.json | jq -r ".manifests[0].digest[7:]"); tar -xOf annlocal.tar blobs/sha256/$d | jq -c "{mediaType, annotations}"
{"mediaType":"application/vnd.oci.image.index.v1+json","annotations":null}
$ d=$(tar -xOf annlocal.tar index.json | jq -r ".manifests[0].digest[7:]"); tar -xOf annlocal.tar blobs/sha256/$d | jq -c ".manifests[] | {platform, annotations}"
{"platform":{"architecture":"arm64","os":"linux"},"annotations":null}
{"platform":{"architecture":"unknown","os":"unknown"},"annotations":{"vnd.docker.reference.digest":"sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925","vnd.docker.reference.type":"attestation-manifest"}}
```

- The first build is the case that failed with `--push`. Here it succeeds, and its ID `ee30c4ba…` is the same manifest every build without annotations made: the index annotation is gone.
- `docker save` writes the stored image as a layout. Its `index.json` has only the name annotations; the image's index has `null`, and so does its linux/arm64 entry. The attestation's entry says the image manifest is `ee30c4ba…` again, the one without `foo=bar`.

So annotate images you push, and read them back from the registry.

```quiz
id: annotation-level
question: "Which `--annotation` puts `foo=bar` on the index's entry for each image manifest, so a client can read it without fetching the manifest?"
options:
  - "`index:foo=bar`"
  - "`foo=bar`"
  - text: "`manifest-descriptor:foo=bar`"
    correct: true
  - "`index-descriptor:foo=bar`"
explain: "`index` annotates the index itself, no prefix annotates the manifest, and `index-descriptor` annotates the entry in an image layout's own `index.json`."
```

```quiz
id: annotation-store
question: "You build with `-t app:1 --annotation org.opencontainers.image.title=App` on the default builder and never push. Where is the annotation?"
options:
  - In the image manifest in the image store
  - In the image config, as a label
  - text: "Nowhere: the Engine's image store does not keep annotations, without an error"
    correct: true
  - In the attestation manifest
explain: "`docker save` of such an image shows `null` annotations on the index and the manifest. Push the image to keep them."
```

## Images without a tag

Build with `--output type=image` and no name, and the image still needs some name in the containerd store. On the `docker` driver it gets `moby-dangling@<digest>`; `dangling-name-prefix` replaces `moby-dangling`:

```console runnable
$ docker buildx build --progress=plain --provenance=false --output type=image . 2>&1 | grep -E "^#[0-9]+ (naming|unpacking)"
#7 naming to moby-dangling@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
#7 unpacking to moby-dangling@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
$ docker buildx build --progress=plain --provenance=false --output type=image,dangling-name-prefix=nightly . 2>&1 | grep -E "^#[0-9]+ (naming|unpacking)"
#7 naming to nightly@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
#7 unpacking to nightly@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
$ docker image ls --filter dangling=true --format "{{.Repository}}|{{.Tag}}|{{.ID}}"
<none>|<none>|ee30c4ba610a
$ docker image ls -a --format "{{.Repository}}|{{.Tag}}|{{.ID}}" | grep -c nightly
0
```

`docker image ls` shows both as one untagged image. The names are there, one level down, in the containerd that the lab node's Engine runs (the `moby` namespace is the Engine's):

```console runnable
$ sudo ctr --address /var/run/docker/containerd/containerd.sock -n moby images ls -q | grep -E "^(nightly|moby-dangling)"
moby-dangling@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
nightly@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
```

`name-canonical=true` goes the other way: besides the name, it stores `name@<digest>` (from the docs: "Add additional canonical name `name@<digest>`"):

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=ex/canon:2.0,name-canonical=true .
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ docker image inspect ex/canon:2.0 --format "{{json .RepoTags}}" | jq -r ".[]" | grep canon
ex/canon:2.0
ex/canon:2.0@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ docker image ls --digests ex/canon
REPOSITORY   TAG       DIGEST                                                                    IMAGE ID       CREATED         SIZE
ex/canon     2.0       sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925   ee30c4ba610a   8 minutes ago   16.9MB
ex/canon     2.0       sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925   ee30c4ba610a   8 minutes ago   16.9MB
```

The second row is the canonical name. `docker image ls` shows it as another `2.0` row, since it splits the name at the last `:` before the digest.

## Pushing by digest

`push-by-digest=true` pushes the image without a tag. The `docker` driver refuses it:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/bydigest,push-by-digest=true,push=true . 2>&1 | tail -1
ERROR: failed to build: push-by-digest is currently not implemented for docker driver, please create a new builder instance
```

On `exb`, with `--metadata-file` to catch what was pushed:

```console runnable
$ docker buildx build --builder exb -q --provenance=false --metadata-file pbd.json --output type=image,name=localhost:5000/ex/bydigest,push-by-digest=true,push=true .
sha256:af8974b197bbdbc35ca1b6869c0e76da6780f6cba2443ad439fd3a8f0ba3f7fb
$ jq -S "del(.\"buildx.build.ref\")" pbd.json
{
  "buildx.build.provenance": {
    "buildType": "https://mobyproject.org/buildkit@v1",
…
  },
  "containerimage.config.digest": "sha256:af8974b197bbdbc35ca1b6869c0e76da6780f6cba2443ad439fd3a8f0ba3f7fb",
  "containerimage.descriptor": {
    "digest": "sha256:eab8b3f993dabc3cb70b89256dd415639d7d1b0deb0abd2e556e9a2034f41093",
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "platform": {
      "architecture": "arm64",
      "os": "linux"
    },
    "size": 671
  },
  "containerimage.digest": "sha256:eab8b3f993dabc3cb70b89256dd415639d7d1b0deb0abd2e556e9a2034f41093",
  "image.name": "localhost:5000/ex/bydigest"
}
$ crane ls --insecure localhost:5000/ex/bydigest
Error: reading tags for localhost:5000/ex/bydigest: GET http://localhost:5000/v2/ex/bydigest/tags/list?n=1000: NAME_UNKNOWN: repository name not known to registry; map[name:ex/bydigest]
$ crane manifest --insecure localhost:5000/ex/bydigest@$(jq -r ".\"containerimage.digest\"" pbd.json) | jq -r .mediaType
application/vnd.oci.image.manifest.v1+json
```

- `-q` printed the **config** digest, `af8974b1…`; Buildx prints that one when the result has it, as the reproducible builds lesson of this module shows in the source.
- `containerimage.digest` is the manifest, `eab8b3f9…`. That is the only handle on the pushed image: the registry has no tag for it, so `crane ls` finds nothing.
- The manifest is there all the same, fetched by digest.

The use is CI that builds each platform on its own machine, pushes each by digest, and then joins the digests under one tag with `docker buildx imagetools create`, as in [[multi-platform-and-cache]].

## A registry without TLS

`localhost:5000` works over plain HTTP because BuildKit, like the Engine, allows that for localhost. The same registry at the node's own address does not:

```console runnable
$ ip=$(hostname -i); echo $ip
172.19.0.3
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=$ip:5000/ex/ins:1,push=true . 2>&1 | tail -1
ERROR: failed to build: failed to solve: failed to push 172.19.0.3:5000/ex/ins:1: failed to do request: Head "https://172.19.0.3:5000/v2/ex/ins/blobs/sha256:af8974b197bbdbc35ca1b6869c0e76da6780f6cba2443ad439fd3a8f0ba3f7fb": http: server gave HTTP response to HTTPS client
$ docker buildx build --builder exb -q --provenance=false --output type=image,name=$ip:5000/ex/ins:1,push=true,registry.insecure=true .
sha256:af8974b197bbdbc35ca1b6869c0e76da6780f6cba2443ad439fd3a8f0ba3f7fb
$ crane ls --insecure localhost:5000/ex/ins
1
```

The error names the problem: BuildKit tried `https://`, and the registry answered in plain HTTP. `registry.insecure=true` lets this one export use plain HTTP. It only affects the push; pulling a base image from such a registry is configured on the builder instead.

## Keeping the image out of the store

`store` and `unpack` decide what happens in the image store:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=ex/nostore:1,store=false .
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ docker image ls ex/nostore --format "{{.Repository}}:{{.Tag}} {{.ID}}"; docker image inspect ex/nostore:1 --format "{{.Id}}" 2>&1

Error response from daemon: No such image: ex/nostore:1
$ docker buildx build -q --provenance=false --output type=image,name=ex/nounpack:1,unpack=false .
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
$ docker image ls ex/nounpack --format "{{.Repository}}:{{.Tag}} {{.ID}}"
ex/nounpack:1 ee30c4ba610a
$ docker run --rm ex/nounpack:1 wc -l /numbers.txt
400000 /numbers.txt
```

- `store=false` built the image and kept no image: `docker image ls` printed nothing, and `inspect` does not know the name.
- `unpack=false` stored the image without extracting it. `docker run` still works; the layers are unpacked when the container is created instead. `--push` sets `unpack=false`, as its help line said: there is no reason to unpack an image you are sending away.

With `push=true`, `store=false` gives a push that leaves nothing behind in the image store:

```console runnable
$ docker buildx build -q --provenance=false --output type=image,name=localhost:5000/ex/ps:1,push=true,store=false . ; crane ls --insecure localhost:5000/ex/ps; docker image ls localhost:5000/ex/ps --format "{{.Repository}}:{{.Tag}}" | wc -l
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
1
0
```

The tag `1` is in the registry, and no line matches in `docker image ls`.

## Files instead of images

The `local` and `tar` exporters skip the image and write the result's **files**. Exported as it is, the result is the whole filesystem of the final stage. To export only what you made, end with a stage that contains nothing else:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS gen
RUN echo "report generated in build" > /report.txt

FROM scratch AS export
COPY --from=gen /report.txt /
$ docker build --progress=plain --target export --output type=local,dest=out . 2>&1 | sed -n "/exporting to client/,/DONE/p"
#7 exporting to client directory
#7 copying files 59B done
#7 DONE 0.0s
$ ls -ln out
total 4
-rw-r--r-- 1 1000 1000 26 Oct 13 08:57 report.txt
$ docker build -q --target export -o - . > out.tar; tar -tvf out.tar
-rw-r--r-- 0/0        26 2026-09-29 16:56:16 report.txt
```

- `exporting to client directory` and `copying files 59B`: the files go from the builder to the client, the `docker` command, which writes them. On a remote builder they travel over the network the same way.
- The file is owned by `1000 1000`, you. In the build it belonged to root, but the client writes what it receives as the user who runs it, and only root can give a file to another owner.
- `-o -` is short for `type=tar,dest=-`: a tar file on standard output. `-o out`, with no `type=`, is short for `type=local,dest=out`.
- The name does not change the type. `-o out.tar` is still `type=local`, so it makes a folder called `out.tar`. Here the Dockerfile is `FROM scratch` and `COPY hello.txt /`:

```console runnable
$ docker buildx build -q -o out.tar . ; ls -ld out.tar; ls out.tar

drwx------ 2 learner learner 4096 Oct 13 08:58 out.tar
hello.txt
```

  To get a tar file, write `-o - > out.tar` as above, or `--output type=tar,dest=out.tar`.

Export the `gen` stage instead, and you get alpine's whole filesystem, 8.56 MB of it:

```console runnable
$ docker build --progress=plain --target gen -o type=local,dest=gen-out . 2>&1 | grep -E "copying files"; ls gen-out | tr "\n" " "; echo
#6 copying files 8.56MB 0.0s done
bin dev etc home lib media mnt opt proc report.txt root run sbin srv sys tmp usr var 
```

This pattern turns Docker into a build tool: compile a binary, generate docs or run a code generator with a pinned toolchain in a container, and get plain files on your machine.

### An export folder inside the context

An export folder inside the build context becomes part of the **next** build's context. This Dockerfile copies the whole context and lists it:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS gen
COPY . /src
RUN ls /src > /report.txt

FROM scratch AS export
COPY --from=gen /report.txt /
$ docker build --progress=plain --target export -o dist . 2>&1 | grep -E "transferring context"; cat dist/report.txt
#3 transferring context: 2B done
#5 transferring context: 5.00MB 0.0s done
Dockerfile
data.bin
$ docker build --progress=plain --target export -o dist . 2>&1 | grep -E "transferring context"; cat dist/report.txt
#3 transferring context: 2B done
#4 transferring context: 149B done
Dockerfile
data.bin
dist
$ echo dist > .dockerignore
$ docker build --progress=plain --target export -o dist . 2>&1 | grep -E "transferring context"; cat dist/report.txt
#3 transferring context: 45B done
#4 transferring context: 104B done
Dockerfile
data.bin
```

- The first `transferring context` line of each build loads `.dockerignore` (2 bytes when there is none); the second sends the context.
- The second build's context has `dist` in it, from the first build's export, and the report lists it. Only 149 bytes crossed because BuildKit sends only what changed since the last build.
- With `dist` in `.dockerignore`, it is left out again.

A Dockerfile that never copies the context, like the report example above, is not affected: BuildKit only sends the files a build uses.

### One folder per platform

For a multi-platform build, the `local` exporter writes one folder per platform. The docs' example starts with `FROM busybox AS build` and a `RUN`, which for a foreign platform needs emulation. This version runs its `RUN` on the builder's own platform and only writes the file for each target, so it needs none:

```console runnable
$ cat Dockerfile
FROM --platform=$BUILDPLATFORM busybox AS build
ARG TARGETOS
ARG TARGETARCH
RUN mkdir /out && echo foo > /out/hello-$TARGETOS-$TARGETARCH

FROM scratch
COPY --from=build /out /
$ docker buildx build -q --platform linux/amd64,linux/arm64 --output type=local,dest=./output .; find output | sort

output
output/linux_amd64
output/linux_amd64/hello-linux-amd64
output/linux_arm64
output/linux_arm64/hello-linux-arm64
$ docker buildx build -q --platform linux/amd64,linux/arm64 --output type=local,dest=./flat,platform-split=false .; find flat | sort

flat
flat/hello-linux-amd64
flat/hello-linux-arm64
$ docker buildx build -q --platform linux/amd64 --output type=local,dest=./one .; find one | sort

one
one/hello-linux-amd64
$ docker buildx build -q --platform linux/amd64 --output type=local,dest=./onesplit,platform-split=true .; find onesplit | sort

onesplit
onesplit/linux_amd64
onesplit/linux_amd64/hello-linux-amd64
```

(`-q` prints an empty line here: a file export has no image digest to print.)

- By default, several platforms get `linux_amd64` and `linux_arm64` folders, and one platform gets none.
- `platform-split=false` merges the platforms into one folder; `platform-split=true` makes a folder even for one platform.

Merging fails when two platforms write the same file name. With `echo $TARGETARCH > /out/hello` instead:

```console runnable
$ docker buildx build -q --platform linux/amd64,linux/arm64 --output type=local,dest=./flat,platform-split=false . 2>&1 | tail -1; ls flat 2>&1
ERROR: failed to build: failed to solve: cannot overwrite hello from linux/arm64 with linux/amd64 when split option is disabled
```

The `tar` exporter always splits a multi-platform result. `platform-split` is marked "`local` exporter only" in the docs' table, and `platform-split=false` makes no difference:

```console runnable
$ docker buildx build -q --platform linux/amd64,linux/arm64 --output type=tar,dest=plat.tar .; tar -tvf plat.tar

drwxr-xr-x 0/0         0 1970-01-01 00:00:00 linux_amd64/
-rw-r--r-- 0/0         4 2026-09-29 16:52:52 linux_amd64/hello-linux-amd64
drwxr-xr-x 0/0         0 1970-01-01 00:00:00 linux_arm64/
-rw-r--r-- 0/0         4 2026-09-29 16:52:52 linux_arm64/hello-linux-arm64
$ docker buildx build -q --platform linux/amd64,linux/arm64 --output type=tar,dest=platflat.tar,platform-split=false .; tar -tvf platflat.tar

drwxr-xr-x 0/0         0 1970-01-01 00:00:00 linux_amd64/
-rw-r--r-- 0/0         4 2026-09-29 16:52:52 linux_amd64/hello-linux-amd64
drwxr-xr-x 0/0         0 1970-01-01 00:00:00 linux_arm64/
-rw-r--r-- 0/0         4 2026-09-29 16:52:52 linux_arm64/hello-linux-arm64
```

The platform folders the exporter adds are dated 1970, the Unix epoch; the files keep the times they had in the build.

```quiz
id: export-whole-fs
question: A Dockerfile's final stage is `FROM alpine:3.22` plus one `COPY app /usr/local/bin/`. What does `docker build -o out .` write?
options:
  - Only `app`
  - text: Alpine's whole filesystem, with `app` in `out/usr/local/bin/`
    correct: true
  - A tar file
  - Nothing without `--target`
explain: The local exporter writes everything in the result. Use a `FROM scratch` stage to export only your files.
```

```quiz
id: tar-split
question: "`--platform linux/amd64,linux/arm64 --output type=tar,dest=out.tar,platform-split=false`: what is in `out.tar`?"
options:
  - The two platforms' files merged at the top level
  - text: "A `linux_amd64/` and a `linux_arm64/` folder; the tar exporter ignores `platform-split`"
    correct: true
  - Only the builder's own platform
  - An error, because tar cannot hold two platforms
explain: "The docs mark `platform-split` as `local` exporter only, and the tar listing was the same with and without it."
```

## OCI layouts and `docker load` archives

The `oci` and `docker` exporters write a whole image to a file instead of to a store. The docs say "The `docker` driver doesn't support these exporters" (from the docs); with the containerd image store, it does:

```console runnable
$ docker buildx build -q --provenance=false --output type=oci,dest=img.tar,name=ex/app:oci . && tar -tvf img.tar
sha256:d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
drwxr-xr-x 0/0         0 1970-01-01 00:00:00 blobs/
drwxr-xr-x 0/0         0 1970-01-01 00:00:00 blobs/sha256/
-r--r--r-- 0/0   4123084 1970-01-01 00:00:00 blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
-r--r--r-- 0/0       821 1970-01-01 00:00:00 blobs/sha256/d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
-r--r--r-- 0/0    844384 1970-01-01 00:00:00 blobs/sha256/da76e50b0455ec46e5fdff347cae0a34f5a47db169eec14b9fbd3a76dcaa19f0
-r--r--r-- 0/0       671 1970-01-01 00:00:00 blobs/sha256/ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
-rw-r--r-- 0/0       455 1970-01-01 00:00:00 index.json
-r--r--r-- 0/0        30 1970-01-01 00:00:00 oci-layout
```

- `-q` printed the config digest `d8c93772…` this time, where the `image` exporter's builds printed the manifest digest `ee30c4ba…`.
- `blobs/sha256/` holds four blobs, each named by its digest: alpine's layer (4,123,084 bytes), the config (821), the numbers layer (844,384) and the manifest (671).
- `index.json` is the entry point, and `oci-layout` says which version of the layout this is.

```console runnable
$ tar -xOf img.tar oci-layout; echo; tar -xOf img.tar index.json | jq .
{"imageLayoutVersion":"1.0.0"}
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925",
      "size": 671,
      "annotations": {
        "io.containerd.image.name": "docker.io/ex/app:oci",
        "org.opencontainers.image.created": "2026-09-29T16:52:57Z",
        "org.opencontainers.image.ref.name": "oci"
      },
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
    }
  ]
}
$ tar -xOf img.tar manifest.json | jq .
tar: manifest.json: not found in archive
```

- `name=ex/app:oci` became two annotations: the full name for containerd, and the tag alone as `org.opencontainers.image.ref.name`, which is how OCI tools find an image in a layout.
- `org.opencontainers.image.created` is the time of the export, which the reproducible builds lesson of this module pins with `SOURCE_DATE_EPOCH`.
- There is no `manifest.json`, although the docs' example tree for `type=oci` shows one. That file is the `docker` exporter's.

`tar=false` writes the layout as a folder instead:

```console runnable
$ docker buildx build -q --provenance=false --output type=oci,dest=imgdir,tar=false . && find imgdir | sort
sha256:d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
imgdir
imgdir/blobs
imgdir/blobs/sha256
imgdir/blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
imgdir/blobs/sha256/d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
imgdir/blobs/sha256/da76e50b0455ec46e5fdff347cae0a34f5a47db169eec14b9fbd3a76dcaa19f0
imgdir/blobs/sha256/ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
imgdir/index.json
imgdir/ingest
imgdir/oci-layout
```

The extra `ingest` folder is containerd's scratch space for blobs being written, and it is left behind empty (`find` counts only the folder itself):

```console runnable
$ find imgdir/ingest | wc -l
1
```

A layout folder is also something a later build can start from, as a named build context with the `oci-layout://` scheme and the manifest's digest:

```console runnable
$ cat Dockerfile.fromlayout
FROM base
RUN wc -l /numbers.txt
$ docker buildx build --progress=plain --no-cache -f Dockerfile.fromlayout --build-context base=oci-layout://./imgdir@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 . 2>&1 | grep -E "^#[0-9]+ (\[|[0-9.]+ 400000)|ERROR" | head
#1 [internal] load build definition from Dockerfile.fromlayout
#2 [context base] load metadata for docker.io/library/base@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
#3 [internal] load .dockerignore
#4 [context base] OCI load from client
#5 [1/2] RUN wc -l /numbers.txt
#5 0.277 400000 /numbers.txt
```

`FROM base` is replaced by the layout: `[context base] OCI load from client` reads the image from the folder on the client's side, and nothing is pulled from a registry, even though step `#2` spells the name as `docker.io/library/base`.

The `docker` exporter writes the same layout **plus** `manifest.json`, the file `docker load` reads:

```console runnable
$ docker buildx build -q --provenance=false --output type=docker,dest=d.tar,name=ex/app:dock . && tar -tf d.tar
sha256:d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
blobs/
blobs/sha256/
blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
blobs/sha256/d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
blobs/sha256/da76e50b0455ec46e5fdff347cae0a34f5a47db169eec14b9fbd3a76dcaa19f0
blobs/sha256/ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
index.json
manifest.json
oci-layout
$ tar -xOf d.tar manifest.json | jq .
[
  {
    "Config": "blobs/sha256/d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3",
    "RepoTags": [
      "ex/app:dock"
    ],
    "Layers": [
      "blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
      "blobs/sha256/da76e50b0455ec46e5fdff347cae0a34f5a47db169eec14b9fbd3a76dcaa19f0"
    ]
  }
]
$ docker image rm ex/app:dock 2>&1; docker load -i d.tar
Error response from daemon: No such image: ex/app:dock
Loaded image: ex/app:dock
```

- `manifest.json` lists, for each image, its config, its tags and its layers in order, as paths inside the tar.
- The `rm` shows the image was not in the store before; `docker load` put it there under the name in `RepoTags`.

The docs' table says `oci-mediatypes` defaults to `false` for `type=docker`. At compatibility version 30 it does not, and you have to ask for Docker media types:

```console runnable
$ tar -xOf d.tar index.json | jq -c ".manifests[] | {mediaType, annotations}"
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":{"io.containerd.image.name":"docker.io/ex/app:dock","org.opencontainers.image.created":"2026-09-29T16:52:58Z","org.opencontainers.image.ref.name":"dock"}}
$ docker buildx build -q --provenance=false --output type=docker,dest=d2.tar,name=ex/app:dock2,oci-mediatypes=false . && tar -xOf d2.tar index.json | jq -r ".manifests[0].mediaType"
sha256:d8c937727fdf77e3c8474b57f01407fd7a1e878880e9a638cf2b11333c8894a3
application/vnd.docker.distribution.manifest.v2+json
```

Without `dest`, `type=docker` on the `docker` driver loads the image directly. Buildx swaps the exporter (from the source, `build/opt.go`: `if e.Output == nil { if nodeDriver.IsMobyDriver() { e.Type = "image" } …`), so the steps are the same as for `type=image`:

```console runnable
$ docker buildx build --progress=plain --provenance=false --output type=docker,name=ex/app:direct . 2>&1 | grep -E "^#[0-9]+ (exporting to|naming|unpacking|sending|importing)"; docker image ls ex/app --format "{{.Repository}}:{{.Tag}}"
#7 exporting to image
#7 naming to docker.io/ex/app:direct done
#7 unpacking to docker.io/ex/app:direct done
ex/app:direct
ex/app:dock
ex/app:1
```

Both exporters also take `compression`, `compression-level`, `force-compression`, `oci-mediatypes`, `annotation.<key>` and `rewrite-timestamp`, with the same meaning as for `image`.

```quiz
id: oci-vs-docker
question: "Which file does a `type=docker` tar have that a `type=oci` tar does not?"
options:
  - "`index.json`"
  - "`oci-layout`"
  - text: "`manifest.json`, the list of configs, tags and layers that `docker load` reads"
    correct: true
  - "`blobs/sha256/`"
explain: "Both write an OCI layout. The `docker` exporter adds `manifest.json`; the docs' example tree for `type=oci` shows one too, but the real `oci` tar has none."
```

## Several outputs in one build

`--output` can be given more than once (BuildKit and Buildx 0.13 and later, from the docs). The docs' example uses `tag=`, which is not a key, so it fails as it did above:

```console runnable
$ docker buildx build -q --provenance=false --output type=registry,tag=localhost:5000/ex/multi:1 --output type=local,dest=multi-out --load . 2>&1 | tail -1
ERROR: failed to build: tag is needed when pushing to registry
$ docker buildx build --progress=plain --provenance=false --output type=registry,name=localhost:5000/ex/multi:1 --output type=local,dest=multi-out --load . 2>&1 | grep -E "^#[0-9]+ (exporting to|naming|pushing manifest|copying|unpacking|DONE)|ERROR"
#1 DONE 0.0s
#2 DONE 0.4s
#3 DONE 0.0s
#4 DONE 0.0s
#7 exporting to image
#7 naming to moby-dangling@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
#7 unpacking to moby-dangling@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
#7 DONE 0.0s
#8 exporting to client directory
#8 copying files 11.25MB 0.0s done
#8 DONE 0.1s
#9 exporting to image
#9 naming to localhost:5000/ex/multi:1 done
#9 pushing manifest for localhost:5000/ex/multi:1@sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925 done
#9 DONE 0.0s
$ crane ls --insecure localhost:5000/ex/multi; ls multi-out | head -3; docker image ls --format "{{.Repository}}:{{.Tag}}" | grep multi
1
bin
dev
etc
localhost:5000/ex/multi:1
```

With `name=`, one build ran three exporters, each a step of its own:

- `#7` is `--load`. It has no name of its own, since `name=` belongs to the registry output, so the image is stored as `moby-dangling@…`.
- `#8` writes the files into `multi-out`, all 11.25 MB of the final stage.
- `#9` names and pushes the image. On the `docker` driver the pushed name is also kept in the image store.

`--push` and a file output work together the same way, and so do `--load` and an OCI file on `exb`, where `-t` names the loaded image:

```console runnable
$ docker buildx build -q --provenance=false -t localhost:5000/ex/multi:2 --push --output type=local,dest=multi2 . 2>&1 | tail -1; crane ls --insecure localhost:5000/ex/multi; ls multi2 2>&1 | head -2
sha256:ee30c4ba610a742e2859fd5655f6f5d754f3c7377d163614ab5ee560c082e925
1
2
bin
dev
$ docker buildx build --builder exb -q --provenance=false -t ex/multi:3 --load --output type=oci,dest=m3.tar . 2>&1 | tail -1; docker image ls ex/multi --format "{{.Repository}}:{{.Tag}}"; ls -l m3.tar | awk "{print \$5, \$9}"
sha256:bce50f65eaf5ffa54bf3c47d86fcd6fdb07877c7ea6e7dcd5d459f05b5bb9d73
ex/multi:3
4976128 m3.tar
```

## On a `docker-container` builder

A `docker-container` builder has no image store the Engine can see, so with no output it keeps the result in its cache and says so:

```console runnable
$ docker buildx build --builder exb . 2>&1 | grep -A3 WARNING
WARNING: No output specified with docker-container driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
$ docker buildx build --builder exb --progress=plain -o type=cacheonly . 2>&1 | grep -c WARNING
0
```

The docs show the warning on four lines; this Buildx prints it on one. Asking for `type=cacheonly` gives the same result with no warning, which is what a CI job that only checks a build compiles wants.

A tag alone is not an output:

```console runnable
$ docker buildx build --builder exb --progress=plain --provenance=false -t ex/nowhere:1 . 2>&1 | grep -c "exporting to"; docker image ls ex/nowhere --format "{{.Repository}}:{{.Tag}}" | wc -l
0
0
```

No export step ran and no image exists. `--load` makes the builder send a `docker` tar to the Engine:

```console runnable
$ docker image rm ex/loaded:1 >/dev/null; docker buildx build --builder exb --progress=plain --provenance=false -t ex/loaded:1 --load . 2>&1 | grep -E "^#[0-9]+ (exporting|sending|importing|naming|unpacking|writing|DONE)" | tail -n 8
#7 importing to docker
#7 DONE 0.0s
#8 exporting to oci image format
#8 exporting layers done
#8 exporting manifest sha256:bce50f65eaf5ffa54bf3c47d86fcd6fdb07877c7ea6e7dcd5d459f05b5bb9d73 done
#8 exporting config sha256:34fecb9b9654e0185bfc85a72ee98275f92702df96c46666788cd4fbb73c38ca done
#8 sending tarball 0.1s done
#8 DONE 0.1s
$ docker image ls ex/loaded --format "{{.Repository}}:{{.Tag}} {{.ID}}"
ex/loaded:1 bce50f65eaf5
```

`exporting to oci image format` builds the tar inside the BuildKit container, `sending tarball` streams it to Buildx, and `importing to docker` hands it to the Engine, like a `docker load`. That round trip is what `--load` costs on a container builder, and it grows with the image.

A builder created with `--driver-opt default-load=true` loads every build that has no other output, as if `--load` were always there:

```console runnable
$ docker buildx create --name exl --driver docker-container --driver-opt default-load=true --bootstrap >/dev/null 2>&1; docker buildx build --builder exl -q --provenance=false -t ex/autoload:1 . >/dev/null 2>&1; docker image ls ex/autoload --format "{{.Repository}}:{{.Tag}}"
ex/autoload:1
$ docker buildx rm exl
exl removed
```

Docker Build Cloud builders, which use the `cloud` driver, behave differently, and this lab cannot run one. The docs describe it this way (from the docs):

- With no output, "Buildx leaves an untagged build result in the cloud build cache and doesn't load it into Docker Engine".
- "If you use `--tag`, Buildx automatically loads the image when the build targets a single platform and runs on one cloud node."
- "To leave a tagged result in the build cache, use `--output type=cacheonly`. Setting `default-load=false` doesn't turn off automatic loading for a tagged cloud build with no explicit output."
- The Docker context decides which Engine receives the image: a local context loads it locally, a remote one into the remote daemon.

```quiz
id: push-shorthand
question: What does `--push` need to know that `-t app:1` does not tell it?
options:
  - Which Dockerfile to use
  - text: Which registry to push to, so the tag must start with a registry host, like `localhost:5000/app:1`
    correct: true
  - The platform
  - Nothing, it pushes to the last registry used
explain: Without a host, the name means Docker Hub (`docker.io/library/app` or `docker.io/<you>/app`).
```

```quiz
id: no-output
question: "On a `docker-container` builder, `docker buildx build -t app:1 .` finishes. Where is `app:1`?"
options:
  - In the Engine's image store
  - In the registry
  - text: "Nowhere: without `--load`, `--push` or `--output`, the result stays in the builder's cache and no export step runs"
    correct: true
  - In the builder's image store, under `app:1`
explain: "The build warns `No output specified with docker-container driver`. Add `--load`, or create the builder with `--driver-opt default-load=true`."
```

```command
id: export-cmd
question: Build the stage named `export` in the current folder and write its files into the folder `out`.
accept:
  - docker build --target export --output type=local,dest=out .
  - docker build --target export -o out .
  - docker build --target export --output out .
  - docker build -o out --target export .
  - docker buildx build --target export -o out .
pattern: '^docker (buildx )?build (--target[ =]export (-o|--output)[ =](type=local,dest=)?out|(-o|--output)[ =](type=local,dest=)?out --target[ =]export) \.$'
```

```command
id: zstd-force-cmd
question: "In one `--output`, push the current folder's image as `localhost:5000/app:1` with every layer compressed with zstd, the base image's layers included."
accept:
  - docker buildx build --output type=image,name=localhost:5000/app:1,push=true,compression=zstd,force-compression=true .
  - docker buildx build --output type=registry,name=localhost:5000/app:1,compression=zstd,force-compression=true .
  - docker build --output type=image,name=localhost:5000/app:1,push=true,compression=zstd,force-compression=true .
pattern: '^docker (buildx )?build (--output|-o)[ =]''?type=(image,name=localhost:5000/app:1,push=true|image,push=true,name=localhost:5000/app:1|registry,name=localhost:5000/app:1),compression=zstd,force-compression=true''? \.$'
```

```command
id: oci-dir-cmd
question: "Write the current folder's image as an OCI image layout into the folder `layout`, not a tar file."
accept:
  - docker buildx build --output type=oci,dest=layout,tar=false .
  - docker build --output type=oci,dest=layout,tar=false .
  - docker buildx build -o type=oci,dest=layout,tar=false .
pattern: '^docker (buildx )?build (--output|-o)[ =]type=oci,(dest=layout,tar=false|tar=false,dest=layout) \.$'
```

```mistakes
- **Two names in `name=` without the inner double quotes.** The second name becomes a field of its own and the build fails with `invalid value`.
- **`-t` and `name=` together**, expecting both. The tags replace `name=` without a warning.
- **`tag=` instead of `name=`**, as in the docs' multiple-exporters example. Unknown keys are ignored, so the push fails with `tag is needed when pushing to registry`, and a misspelled option like `compresion=zstd` does nothing at all.
- **Trusting `compression=zstd` to make every layer zstd.** Layers that already have a blob keep it; add `force-compression=true`, and empty the cache when the level matters.
- **Trusting the docs' zstd table.** Levels 3 to 5 are the default speed, 6 to 9 better and 10 to 22 best, and for regular data a higher level can be larger.
- **`oci-mediatypes=false` with the default provenance.** It fails; add `--provenance=false` if you really need Docker media types.
- **Expecting a tag after `push-by-digest=true`.** There is none: keep the digest from `--metadata-file`.
- **Exporting without `--target` and a scratch stage**, then finding a whole Linux filesystem in `out`.
- **Exporting into the build context without ignoring it.** A later `COPY . …` copies the export back in. Add the folder to `.dockerignore`.
- **Expecting `-t` alone to put an image anywhere on a `docker-container` builder.** Add `--load` or `--push`, or create the builder with `default-load=true`.
```

## Practice

```task
id: export-report
title: Export a file from a build
goal: |
  In `~/lab/m05/export`, write a Dockerfile with a stage `gen` based on `alpine:3.22` that writes `/report.txt` containing `report generated in build`, and a stage `export` that is `FROM scratch` and copies only that file. Export it into `~/lab/m05/export/out` with the local exporter.
hints:
  - "`docker build --target export --output type=local,dest=out .`"
checks:
  - name: out/report.txt has the report
    run: cat /home/learner/lab/m05/export/out/report.txt
    expect: report generated in build
  - name: out holds only report.txt
    run: ls -A /home/learner/lab/m05/export/out
    expect: report.txt
solution: |
  mkdir -p /home/learner/lab/m05/export && cd /home/learner/lab/m05/export
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22 AS gen
  RUN echo "report generated in build" > /report.txt
  FROM scratch AS export
  COPY --from=gen /report.txt /
  EOF
  docker build --target export --output type=local,dest=out .
  cd ~
```

```task
id: push-site
title: Build and push in one step
goal: |
  The button below makes sure `~/lab/m05/site` has the two-stage site Dockerfile from Lesson 2 and that `registry:3` runs as `registry` on port 5000. Build that Dockerfile and push the result straight to the registry as `localhost:5000/learn/site:2.0`, in **one** `docker build` command.
hints:
  - "`docker build -t localhost:5000/learn/site:2.0 --push .`"
setup: |
  mkdir -p /home/learner/lab/m05/site && cd /home/learner/lab/m05/site
  [ -f Dockerfile ] || cat > Dockerfile <<'EOF'
  FROM node:22-alpine AS build
  RUN mkdir /out && node -e "require('fs').writeFileSync('/out/index.html', '<h1>built by node ' + process.version + '</h1>\n')"
  FROM nginx:alpine
  COPY --from=build /out/index.html /usr/share/nginx/html/
  EOF
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: The registry lists the tag 2.0
    run: curl -s localhost:5000/v2/learn/site/tags/list | jq -r '.tags | index("2.0") != null'
    expect: "true"
  - name: Pulled back from the registry, it serves the node-built page
    run: docker run --rm --pull always localhost:5000/learn/site:2.0 cat /usr/share/nginx/html/index.html
    match: '<h1>built by node v22\.\d+\.\d+</h1>'
solution: |
  cd /home/learner/lab/m05/site
  docker build -t localhost:5000/learn/site:2.0 --push .
  cd ~
```

```task
id: zstd-push
title: Push an image whose every layer is zstd
goal: |
  The button below writes `~/lab/m05/zstd/Dockerfile`, which is `alpine:3.22` plus one small file, and makes sure `registry:3` runs as `registry` on port 5000. With the default builder, build it and push it as `localhost:5000/learn/note:zstd` so that **every** layer in the image is compressed with zstd, alpine's layer included.
hints:
  - "`compression=zstd` alone keeps alpine's layer as the gzip blob it was pulled as."
  - "`docker buildx build --output type=image,name=localhost:5000/learn/note:zstd,push=true,compression=zstd,force-compression=true .`"
setup: |
  mkdir -p /home/learner/lab/m05/zstd && cd /home/learner/lab/m05/zstd
  printf 'FROM alpine:3.22\nRUN echo "compressed with zstd" > /note.txt\n' > Dockerfile
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: The registry has the tag zstd
    run: crane ls --insecure localhost:5000/learn/note 2>/dev/null | grep -x zstd
    expect: zstd
  - name: Both layers are tar+zstd
    run: crane manifest --insecure --platform linux/$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/') localhost:5000/learn/note:zstd 2>/dev/null | jq -r '.layers[].mediaType' | sort | uniq -c | awk '{print $1, $2}'
    expect: 2 application/vnd.oci.image.layer.v1.tar+zstd
  - name: Pulled fresh, it runs
    run: docker image rm localhost:5000/learn/note:zstd >/dev/null 2>&1; docker run --rm --pull always localhost:5000/learn/note:zstd cat /note.txt 2>&1 | tail -1
    expect: compressed with zstd
solution: |
  cd /home/learner/lab/m05/zstd
  docker buildx build --output type=image,name=localhost:5000/learn/note:zstd,push=true,compression=zstd,force-compression=true .
  cd ~
```

```exercise
id: artifacts-stage
title: Add an artifacts stage
prompt: |
  This Dockerfile builds a small release into `/out` and serves it with nginx. Add a stage named `artifacts` so that

  - `docker build --target artifacts -o dist .` writes **only** `index.html` and `version.txt` into `dist`, at its top level
  - a plain `docker build .` still produces the nginx image

  The checker runs both builds.
file: /home/learner/lab/m05/artifacts/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 AS build
  RUN mkdir /out && echo '<h1>release</h1>' > /out/index.html && echo 1.4.0 > /out/version.txt

  FROM nginx:alpine
  COPY --from=build /out/ /usr/share/nginx/html/
lint:
  - name: Has a scratch stage named artifacts
    match: '^FROM scratch AS artifacts'
checks:
  - name: The artifacts export holds exactly index.html and version.txt
    run: cd /home/learner/lab/m05/artifacts && rm -rf dist && docker build -q --target artifacts -o dist . >/dev/null 2>&1; ls -A dist 2>/dev/null | tr '\n' ' '
    expect: index.html version.txt
  - name: The exported version is 1.4.0
    run: cat /home/learner/lab/m05/artifacts/dist/version.txt
    expect: 1.4.0
  - name: A plain build is still the nginx image
    run: cd /home/learner/lab/m05/artifacts && docker build -q -t artifacts-check . >/dev/null && docker run --rm artifacts-check sh -c 'command -v nginx >/dev/null && cat /usr/share/nginx/html/version.txt'
    expect: 1.4.0
solution: |
  FROM alpine:3.22 AS build
  RUN mkdir /out && echo '<h1>release</h1>' > /out/index.html && echo 1.4.0 > /out/version.txt

  FROM scratch AS artifacts
  COPY --from=build /out/ /

  FROM nginx:alpine
  COPY --from=build /out/ /usr/share/nginx/html/
```
