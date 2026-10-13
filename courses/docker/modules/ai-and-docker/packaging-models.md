---
id: packaging-models
title: Packaging and sharing models
summary: "A model is an OCI artifact, so it can be built from a file, given a license and a default context, pushed to any registry and pulled back like an image. Package a GGUF file and read the artifact layer by layer, make a variant that changes only the configuration, compare Docker's format with CNCF ModelPack, find out which side of a push talks to the registry and why localhost is not where you think, and ship a model through a registry and back."
minutes: 27
objectives:
  - Package a GGUF file, with a license, a chat template and a context size, into a model artifact
  - Read a model artifact's manifest, layers, annotations and configuration in a registry
  - Create a variant with --from and explain what it shares with the original
  - Push a model to a registry and pull it back, knowing which process talks to the registry
sources:
  - title: docker model package
    url: https://docs.docker.com/reference/cli/docker/model/package/
  - title: Publish a model
    url: https://docs.docker.com/ai/model-runner/get-started/#publish-a-model
  - title: docker model push
    url: https://docs.docker.com/reference/cli/docker/model/push/
  - title: docker model tag
    url: https://docs.docker.com/reference/cli/docker/model/tag/
resources:
  - title: "CNCF ModelPack specification"
    url: https://github.com/modelpack/model-spec
    kind: spec
    note: "The vendor-neutral format behind --format cncf: its manifest, config and layer media types."
  - title: "OCI artifacts guidance"
    url: https://github.com/opencontainers/image-spec/blob/main/artifacts-guidance.md
    kind: spec
    note: "How a registry stores things that are not container images, which is what a model is."
  - title: "GGUF metadata keys"
    url: https://github.com/ggml-org/ggml/blob/master/docs/gguf.md
    kind: spec
    note: "What general.file_type, llama.context_length and the other keys in inspect's output mean."
  - title: "crane"
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane.md
    kind: tool
    note: "Reads manifests and configs straight from a registry, as this lesson does."
---

## A model is an artifact

The first lesson took a pulled model apart: a manifest, a small JSON config and a layer holding the GGUF file, the same structure as an image, with media types of its own. A registry does not care what the layers hold, so a model can live in Docker Hub, a private registry or any registry that accepts OCI artifacts. The docs' note on publishing: "This works for any Container Registry supporting OCI Artifacts, not only Docker Hub" (from the docs).

`docker model package` builds that artifact from files on disk. Its sources, one per command:

| Flag | Source (from the reference) |
| --- | --- |
| `--gguf` | "A GGUF file (single file or first shard of a sharded model)" |
| `--safetensors-dir` | "A directory containing .safetensors and configuration files" |
| `--dduf` | "A .dduf (Diffusers Unified Format) archive" |
| `--from` | "An existing packaged model reference" |

and what it can add:

- **`--license`** (`-l`, repeatable): a license file, as its own layer.
- **`--chat-template`**: a Jinja file that replaces the chat template in the GGUF's metadata, the template that turns a list of messages into the text the model reads.
- **`--mmproj`**: the multimodal projector, the extra file that lets a vision model read images.
- **`--context-size`**: a default context, written into the config.
- **`--format`**: `docker` (the default) or `cncf`.
- **`--push`**: send the artifact to a registry. Without it, the artifact goes into the runner's store.

Every path must be absolute. The reference says each flag takes an "absolute path", and the command checks:

```console runnable
$ docker model package --gguf smollm2.gguf lab/smollm2:rel
GGUF path must be absolute.

See 'docker model package --help' for more information
$ docker model package --gguf /home/learner/dm/smollm2.gguf --chat-template chat.jinja lab/x
chat template path must be absolute.
```

For a sharded GGUF model, point `--gguf` at the first shard; the others "must reside in the same directory" and "follow an indexed naming convention (e.g. model-00001-of-00015.gguf)", and are found automatically. A Safetensors directory is walked "including nested subdirectories", and "Each file is packaged as a separate OCI layer" (from the reference).

```quiz
id: package-absolute
question: "`docker model package --gguf smollm2.gguf lab/smollm2:rel`, run in the directory holding that file, answers `GGUF path must be absolute.` Why would a command refuse a path it could resolve itself?"
options:
  - text: "The reference specifies an absolute path for every file flag, and the command checks rather than resolving against a working directory that is not where the packaging happens"
    correct: true
  - text: "The file is not readable, and the message is misleading"
    why: "A permission problem reports a permission problem. This check runs on the string before anything is opened."
  - text: "GGUF files must live under ~ to be packaged"
    why: "Any absolute path works; the lesson uses ~/dm only because that is where the file was put."
  - text: "Only `--gguf` requires it; the other file flags accept relative paths"
    why: "`--chat-template chat.jinja` fails the same way: `chat template path must be absolute.`"
explain: "Each file flag is checked separately, so the second message names the second flag. For a sharded model, point `--gguf` at the first shard: the rest \"must reside in the same directory\" and \"follow an indexed naming convention (e.g. model-00001-of-00015.gguf)\" (from the reference), and are found for you."
```

## Packaging a GGUF file

The GGUF file here is SmolLM2's, copied out of the store: the 270,590,624-byte blob from the first lesson, now `~/dm/smollm2.gguf`.

```console runnable
$ docker model package --gguf /home/learner/dm/smollm2.gguf --context-size 2048 lab/smollm2:ctx2k
Adding GGUF file from "/home/learner/dm/smollm2.gguf"
Setting context size 2048
Loading model to Model Runner...
…
Model loaded successfully
$ docker model ls
MODEL NAME             PARAMETERS  QUANTIZATION    ARCHITECTURE  MODEL ID      CREATED                 CONTEXT  SIZE
lab/smollm2:ctx2k      361.82M     MOSTLY_Q4_K_M   llama         149c3129ef91  Less than a second ago  2048     256.35MiB
nomic-embed-text-v1.5  136.73M     MOSTLY_F16      nomic-bert    653017dd060f  4 months ago            2048     260.86MiB
smollm2:360M-Q4_K_M    361.82 M    IQ2_XXS/Q4_K_M  llama         354bf30d0aa3  18 months ago                    256.35 MiB
```

(One progress line, `Transferred: … MB` redrawn in place up to 258.06 MB, cut.) "Loading model to Model Runner" is the upload: the CLI builds the artifact and streams it to the runner, which stores it. Read the two SmolLM2 rows side by side:

- **The same weights, a new ID.** The GGUF layer is the same blob, but the config differs, so the manifest and its digest differ. Packaging the same file again later gave `f9127ec1b312`: the config records when it was created, so two packagings are never byte-identical.
- **`MOSTLY_Q4_K_M` against `IQ2_XXS/Q4_K_M`.** The command reads `general.file_type` from the file, 15, which llama.cpp calls `MOSTLY_Q4_K_M`: "mostly" because some tensors are kept at other precisions. Docker Hub's artifact describes the same mix another way.
- **CREATED** is now, where the Hub's artifact carries the date Docker packaged it.
- **CONTEXT** 2048, the new default.

`inspect` shows the config, with the GGUF file's own metadata now included:

```console runnable
$ docker model inspect lab/smollm2:ctx2k
{
    "id": "sha256:149c3129ef91396f79a0c477fe8193fa82b78adc2e30bc62335ae768d94043e2",
    "tags": [
        "docker.io/lab/smollm2:ctx2k"
    ],
    "created": 1790643292,
    "config": {
        "format": "gguf",
        "quantization": "MOSTLY_Q4_K_M",
        "parameters": "361.82M",
        "architecture": "llama",
        "size": "256.35MiB",
        "gguf": {
            "general.architecture": "llama",
            "general.basename": "SmolLM2",
            "general.file_type": "15",
            "general.finetune": "Instruct",
            …
            "general.license": "apache-2.0",
            "general.name": "SmolLM2 360M Instruct",
            …
            "llama.attention.head_count": "15",
            "llama.attention.head_count_kv": "5",
            …
            "llama.block_count": "32",
            "llama.context_length": "8192",
            "llama.embedding_length": "960",
            …
            "llama.vocab_size": "49152",
            "tokenizer.chat_template": "{% for message in messages %}{% if loop.first and messages[0]['role'] != 'system' %}{{ '<|im_start|>system\nYou are a helpful AI assistant named SmolLM, trained by Hugging Face<|im_end|>\n' }}{% endif %}…",
            …
        },
        "context_size": 2048
    }
}
```

(Twelve metadata keys and the end of the chat template cut.) What the metadata says:

- **`llama.context_length: 8192`**: the context the model was trained for, its maximum, and the size llama.cpp used when nothing was configured.
- **`llama.block_count: 32`**, **`llama.embedding_length: 960`**, the attention head counts and **`llama.vocab_size: 49152`**: the network's shape, 32 layers of 960-number vectors over a vocabulary of 49,152 tokens.
- **`tokenizer.chat_template`**: the Jinja template that turns messages into text. With no system message, it adds one: "You are a helpful AI assistant named SmolLM, trained by Hugging Face", which is why SmolLM2 introduces itself by that name.
- **`context_size: 2048`**: the default this artifact asks for, outside `gguf`, because it is Docker's setting, not the file's.

## Licenses and chat templates

Both become layers. A package with a license, a template and a 4,096-token default, tagged and pushed to a registry, looks like this there:

```console runnable
$ docker model package --gguf /home/learner/dm/smollm2.gguf --chat-template /home/learner/dm/chat.jinja --license /home/learner/dm/LICENSE --context-size 4096 lab/smollm2:tmpl
Adding GGUF file from "/home/learner/dm/smollm2.gguf"
Setting context size 4096
Adding license file from "/home/learner/dm/LICENSE"
Adding chat template file from "/home/learner/dm/chat.jinja"
Loading model to Model Runner...

Model loaded successfully
$ crane manifest --insecure 172.17.0.2:5000/lab/smollm2:tmpl | jq '.layers[] | {mediaType, size, path: .annotations["org.cncf.model.filepath"]}'
{
  "mediaType": "application/vnd.docker.ai.gguf.v3",
  "size": 270590624,
  "path": "smollm2.gguf"
}
{
  "mediaType": "application/vnd.docker.ai.license",
  "size": 60,
  "path": "LICENSE"
}
{
  "mediaType": "application/vnd.docker.ai.chat.template.jinja",
  "size": 174,
  "path": "chat.jinja"
}
```

(How the model got into that registry comes later in this lesson.) One layer per file, each with its own media type, and each named by its file name in an annotation. The config lists all three in `rootfs.diff_ids`, as an image config lists its layers:

```console runnable
$ crane config --insecure 172.17.0.2:5000/lab/smollm2:tmpl | jq 'del(.config.gguf)'
{
  "config": {
    "format": "gguf",
    "quantization": "MOSTLY_Q4_K_M",
    "parameters": "361.82M",
    "architecture": "llama",
    "size": "256.35MiB",
    "context_size": 4096
  },
  "descriptor": {
    "created": "2026-09-29T02:22:15.228613926Z"
  },
  "rootfs": {
    "type": "rootfs",
    "diff_ids": [
      "sha256:bf6f20a603055433b4b998119e17928fc4a89b35c42855dd7eada105058cae0a",
      "sha256:82bfe9a4b007ddfc692f80d561a812dc1dad494afa12187a2cc6dc0273d7e595",
      "sha256:0fb7270f3e7e698ced97ba15566d34fa6e9afe6484d1ee18a512bc190505e733"
    ]
  }
}
```

`descriptor.created` is the timestamp that makes each packaging unique. The GGUF blob, `bf6f20a6…`, is the same digest as Docker Hub's: a registry that already has it stores it once, and a runner that already has it does not download it again.

```quiz
id: package-blob-shared
question: "A model packaged from SmolLM2's own GGUF file shows the layer digest `bf6f20a6…`, which is also the digest Docker Hub serves for `ai/smollm2`. What follows from that?"
options:
  - text: "The bytes are identical, so a registry that already has that blob stores it once and a runner that already has it downloads nothing"
    correct: true
  - text: "Nothing: the digest covers only the layer's metadata, which is bound to be the same for the same file name"
    why: "A layer digest is over the content. Equal digests mean equal bytes."
  - text: "The package is a reference to Docker Hub's copy and breaks if that tag is deleted"
    why: "The blob is uploaded to whichever registry you push to. Nothing points back at Hub."
  - text: "The two artifacts are interchangeable, so their manifests have the same digest too"
    why: "The manifests differ: this one lists extra layers and a different config."
explain: "Each file becomes its own layer with its own media type - `application/vnd.docker.ai.gguf.v3`, `…ai.license`, `…ai.chat.template.jinja` - and carries its file name in the `org.cncf.model.filepath` annotation. The config lists all of them in `rootfs.diff_ids`, exactly as an image config lists its layers."
```

## Variants with --from

`--from` repackages a model already in the store, changing only what you pass:

```console runnable
$ docker model package --from ai/smollm2:360M-Q4_K_M --context-size 1024 lab/smollm2:1k
Reading model from daemon: "ai/smollm2:360M-Q4_K_M"
Setting context size 1024
Creating lightweight model variant...
Model variant created successfully
$ docker model inspect lab/smollm2:1k | jq '{id, tags, config: (.config | del(.gguf))}'
{
  "id": "sha256:c41fa645278e8112ad62f60711ce30539cb4c14e0bf4441c3ee2a7250c3c92f9",
  "tags": [
    "docker.io/lab/smollm2:1k"
  ],
  "config": {
    "format": "gguf",
    "quantization": "IQ2_XXS/Q4_K_M",
    "parameters": "361.82 M",
    "architecture": "llama",
    "size": "256.35 MiB",
    "context_size": 1024
  }
}
```

A **lightweight variant** is a new config pointing at the original's layers: the quantization and sizes are copied from the Hub's artifact as they were, `ls` shows it as created "18 months ago" like the original, and only `context_size` is new. Three models over the same weights now (the Hub's, the packaged one and the variant), and the difference between counting and measuring:

```console runnable
$ docker model df
TYPE              SIZE
Models            811.79MB
Inference engine  90.45MB
$ sudo find /var/lib/docker/volumes/docker-model-runner-models/_data/blobs -type f | wc -l; sudo du -sh /var/lib/docker/volumes/docker-model-runner-models/_data
5
259M	/var/lib/docker/volumes/docker-model-runner-models/_data
```

`df` adds up each model's size; the volume holds one copy of the GGUF file and a few small configs.

Two forms of `--from` do nothing in v1.2.6, while saying they worked. Without `--context-size`, and with `--push`, the command opens a store of its own in `~/.docker/models`, writes the variant there and prints `Model variant created successfully`:

```console runnable
$ docker model package --from ai/smollm2:360M-Q4_K_M lab/smollm2:same
2026/09/29 02:22:16 INFO Successfully initialized store
Reading model from store: "ai/smollm2:360M-Q4_K_M"
…
Model not found in local store, fetching from daemon...
…
Creating lightweight model variant...
2026/09/29 02:22:16 INFO Writing lightweight model variant
Model variant created successfully
$ docker model ls --json | jq -r '.[].tags[]' | grep -c same; jq -c . ~/.docker/models/models.json
0
{"models":[]}
```

(Fourteen log lines cut.) The runner has no `lab/smollm2:same` and the CLI's own store is empty. `--from … --context-size N --push registry/name` printed the same success and left the registry without the tag (`MANIFEST_UNKNOWN`). Check a variant with `docker model ls` or in the registry before relying on it.

```quiz
id: package-not-reproducible
question: "You package the same GGUF file, license and template twice, with identical flags. Do you get the same artifact?"
options:
  - text: "No. The layers are the same blobs, but the config carries a `descriptor.created` timestamp, so the config and the manifest get new digests"
    correct: true
  - text: "Yes: identical inputs give an identical artifact, which is what content addressing means"
    why: "Content addressing makes equal bytes equal digests - and the timestamp means the config's bytes are not equal."
  - text: "No, because each packaging re-quantizes the weights"
    why: "Packaging copies the file as it is. The quantization in the config is read from the GGUF's metadata."
  - text: "Yes, as long as both runs use the same --context-size"
    why: "The context size is in the config too, but it is not the field that changes between runs."
explain: "So two packagings of one model are distinguishable, and a tag moved between them changes what the tag means even though the weights never changed. The large blob is still uploaded only once, since the registry already has it."
```

```quiz
id: package-from-variant
question: "`docker model package --from ai/smollm2:360M-Q4_K_M --context-size 1024 lab/smollm2:1k` prints `Creating lightweight model variant...`. What is lightweight about it?"
options:
  - text: "It reuses the model already in the store rather than reading a file from disk, so only the configuration changes - here `context_size` becomes 1024"
    correct: true
  - text: "It stores a smaller quantization of the weights, which is where the saving comes from"
    why: "`inspect` reports the same `IQ2_XXS/Q4_K_M` and the same 256.35 MiB. Nothing is requantized."
  - text: "It stores a reference to the source tag, so removing that tag breaks the variant"
    why: "It is its own artifact with its own id; the shared part is blobs, which are reference-counted."
  - text: "It drops the license and chat template layers to save space"
    why: "`--from` changes only what you pass. Layers you do not replace are carried over."
explain: "`Reading model from daemon` is the first line: the source is the runner's store, not the filesystem, which is also why no absolute path is involved. The new artifact gets its own id and tag while the weights stay one copy on disk."
```

## Who talks to the registry

Two commands send models to a registry, from two different places:

- **`docker model package --push`** runs in the CLI. It builds the artifact and uploads it from the machine you type on.
- **`docker model push`** and **`docker model pull`** ask the runner, which does the transfer from inside its container.

The difference decides what `localhost` means. A registry published on the node's port 5000:

```console runnable
$ docker run -d --name registry -p 5000:5000 registry:3
$ docker model package --gguf /home/learner/dm/smollm2.gguf --context-size 2048 --push localhost:5000/lab/smollm2:pushed
Adding GGUF file from "/home/learner/dm/smollm2.gguf"
Setting context size 2048
Pushing model to registry...
time="2026-09-29T00:55:09Z" level=warning msg="reference for unknown type: application/vnd.docker.ai.gguf.v3"
…
time="2026-09-29T00:55:09Z" level=warning msg="reference for unknown type: application/vnd.docker.ai.model.config.v0.1+json"

Model pushed successfully
$ docker model tag lab/smollm2:ctx2k localhost:5000/lab/smollm2:ctx2k && docker model push localhost:5000/lab/smollm2:ctx2k
Model "lab/smollm2:ctx2k" tagged successfully with "localhost:5000/lab/smollm2:ctx2k"

Retrying push (attempt 1/4) in 1s...
…
Failed to push model: push failed after 4 retries: Error: write to registry "localhost:5000/lab/smollm2:ctx2k": pushing layer 0: layer sha256:bf6f20a6…: pushing: failed to do request: Head "http://localhost:5000/v2/lab/smollm2/blobs/sha256:bf6f20a6…": dial tcp [::1]:5000: connect: connection refused
$ docker model tag lab/smollm2:ctx2k 172.17.0.1:5000/lab/smollm2:ctx2k && docker model push 172.17.0.1:5000/lab/smollm2:ctx2k
Model "lab/smollm2:ctx2k" tagged successfully with "172.17.0.1:5000/lab/smollm2:ctx2k"
Failed to push model: Error: write to registry "172.17.0.1:5000/lab/smollm2:ctx2k": pushing layer 0: layer sha256:bf6f20a6…: pushing: failed to do request: Head "https://172.17.0.1:5000/v2/lab/smollm2/blobs/sha256:bf6f20a6…": http: server gave HTTP response to HTTPS client
```

(The upload progress and three retries cut.) Three results:

1. **The CLI's push worked.** On the node, `localhost:5000` is the published registry. The `reference for unknown type` warnings come from the registry library, which does not know Docker's model media types, and are harmless.
2. **The runner's push to `localhost:5000` failed** with `connection refused` on `[::1]:5000`: inside the runner's container, `localhost` is the container itself, where nothing listens on 5000.
3. **The runner's push to `172.17.0.1:5000`**, the node as the runner sees it, reached the registry, but over HTTPS. The runner speaks plain HTTP only to `localhost`, as the Engine does, and this registry has no TLS.

A real registry has TLS, so both commands work against Docker Hub or a company registry: `docker login` first, then, as in the docs, `docker model tag ai/smollm2 myorg/smollm2` and `docker model push myorg/smollm2`, or `docker model package --gguf "$(pwd)/model.gguf" --push myorg/mistral-7b-v0.1:Q4_K_M`. For a plain-HTTP lab registry, the runner needs a registry at its own `localhost`. A container can join another container's network namespace, so it can:

```console runnable
$ docker run -d --name registry --network container:docker-model-runner registry:3
$ docker inspect docker-model-runner --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}'
172.17.0.2
```

`--network container:docker-model-runner` gives the registry the runner's interfaces: `localhost:5000` inside the runner is now the registry, and from the node it is reachable at the runner's address, `172.17.0.2:5000`. It lives only as long as that runner container: a `restart-runner` creates a new namespace and leaves the registry without a network.

## A round trip

With that registry, the runner can push and pull:

```console runnable
$ docker model tag lab/smollm2:ctx2k localhost:5000/lab/smollm2:ctx2k && docker model push localhost:5000/lab/smollm2:ctx2k
Model "lab/smollm2:ctx2k" tagged successfully with "localhost:5000/lab/smollm2:ctx2k"
Downloaded 32.77kB of 270.59MB
…
Downloaded 270.59MB of 270.59MB
Model pushed successfully
$ crane ls --insecure 172.17.0.2:5000/lab/smollm2; crane manifest --insecure 172.17.0.2:5000/lab/smollm2:ctx2k | jq -c '[.config.mediaType, .layers[].mediaType]'
ctx2k
["application/vnd.docker.ai.model.config.v0.1+json","application/vnd.docker.ai.gguf.v3"]
$ docker model rm localhost:5000/lab/smollm2:ctx2k lab/smollm2:ctx2k
Untagged: localhost:5000/lab/smollm2:ctx2k
Untagged: docker.io/lab/smollm2:ctx2k
Deleted: sha256:f9127ec1b31283a787a828ffadd031567c7f2b43397485717fa8c415efd70e53
$ time docker model pull localhost:5000/lab/smollm2:ctx2k
Model pulled successfully

real	0m0.481s
…
$ docker model run localhost:5000/lab/smollm2:ctx2k 'Say ok.' </dev/null
I'm ready when you are.
$ docker model logs 2>&1 | grep 'backend args' | tail -1 | grep -o -- '--ctx-size [0-9]*'
--ctx-size 2048
```

(About 260 progress lines cut; the push's progress says "Downloaded", though it uploads.) Things to see:

- **`crane … --insecure`** reads the registry directly over plain HTTP: the tag list, then the manifest, which holds the config and the GGUF layer.
- **`rm` with both tags deleted the model** (`Deleted: sha256:f9127ec1…`) but not the GGUF blob, which `ai/smollm2` still uses.
- **The pull took half a second**, because only the manifest and the small config were missing. The runner's log says what it did: `model not found in local store, pulling from remote … reference=localhost:5000/lab/smollm2:ctx2k`.
- **The pulled model loaded with `--ctx-size 2048`**, the default packaged into it: the context travels with the artifact.

## CNCF ModelPack

`--format cncf` writes the same files in the **ModelPack** format, a vendor-neutral specification for models in OCI registries:

```console runnable
$ docker model package --gguf /home/learner/dm/smollm2.gguf --format cncf --push localhost:5000/lab/smollm2:cncf
Adding GGUF file from "/home/learner/dm/smollm2.gguf"
Pushing model to registry...
time="2026-09-29T02:13:38Z" level=warning msg="reference for unknown type: application/vnd.cncf.model.weight.v1.raw"


Model pushed successfully
$ crane manifest --insecure localhost:5000/lab/smollm2:cncf | jq 'del(.layers[].annotations)'
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.cncf.model.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.cncf.model.config.v1+json",
    "size": 295,
    "digest": "sha256:5d247e9b41a77d7e9b85a47db6297875d8aa2f9e2ff27afafca9df336ede7529"
  },
  "layers": [
    {
      "mediaType": "application/vnd.cncf.model.weight.v1.raw",
      "size": 270590624,
      "digest": "sha256:bf6f20a603055433b4b998119e17928fc4a89b35c42855dd7eada105058cae0a"
    }
  ]
}
$ crane config --insecure localhost:5000/lab/smollm2:cncf | jq 'del(.config.gguf)'
{
  "descriptor": {
    "createdAt": "2026-09-29T02:13:38.698946923Z",
    "family": "llama"
  },
  "modelfs": {
    "type": "layers",
    "diffIds": [
      "sha256:bf6f20a603055433b4b998119e17928fc4a89b35c42855dd7eada105058cae0a"
    ]
  },
  "config": {
    "architecture": "llama",
    "format": "gguf",
    "paramSize": "361.82M",
    "quantization": "MOSTLY_Q4_K_M"
  }
}
```

(Pushed from the node to the published registry of the section before, with the CLI.) The same blob under other names: an `artifactType` saying "this is a model", a config of type `vnd.cncf.model.config.v1+json` with `modelfs.diffIds` instead of `rootfs.diff_ids`, and the weights as `vnd.cncf.model.weight.v1.raw`. The Docker format is the default and what Docker Hub's `ai/` models use; ModelPack is for registries and tools that share models across vendors.

```quiz
id: who-pushes
question: "On a Linux machine with Docker Engine, a registry without TLS is published with `-p 5000:5000`, and Model Runner runs in its usual container. Which of these gets a model into that registry?"
options:
  - text: "docker model package --gguf /abs/model.gguf --push localhost:5000/team/model:1"
    correct: true
  - text: "docker model tag team/model:1 localhost:5000/team/model:1 then docker model push localhost:5000/team/model:1"
    why: "The runner does the push, and inside its container localhost is the container itself."
  - text: "docker model push 172.17.0.1:5000/team/model:1, after tagging it so"
    why: "That address reaches the machine, but the runner then speaks HTTPS, and this registry answers in plain HTTP."
  - text: "docker model package --from team/model:1 --push localhost:5000/team/model:1"
    why: "In v1.2.6 --from with --push reports success and pushes nothing."
explain: "The package command uploads from the CLI's machine; push and pull are done by the runner."
```

```task
id: ship-model
title: Ship a model with its license and context
goal: |
  `~/lab/models/smollm2.gguf` is a GGUF file and `~/lab/models/LICENSE` its license. A registry without TLS shares the runner's network, so the runner reaches it at `localhost:5000` (from your shell, at the runner container's IP address, port 5000).

  1. Package the file with its license and a default context of 1024 tokens as `lab/smollm2:1k` in the runner's store.
  2. Push it to the registry as `localhost:5000/lab/smollm2:1k`.
  3. Remove both local tags, pull `localhost:5000/lab/smollm2:1k` back from the registry and run it once.
hints:
  - "Paths given to `docker model package` must be absolute."
  - "`docker model tag` then `docker model push`: the runner does the push, so `localhost` is its own."
  - "`docker model rm` takes several references; the pull is quick because the GGUF blob is still in the store."
  - "Read the registry with `crane manifest --insecure <runner IP>:5000/lab/smollm2:1k`."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  docker model rm lab/smollm2:1k localhost:5000/lab/smollm2:1k >/dev/null 2>&1
  docker rm -f -v registry >/dev/null 2>&1
  docker run -d --name registry --network container:docker-model-runner registry:3 >/dev/null 2>&1
  mkdir -p /home/learner/lab/models
  sudo cat /var/lib/docker/volumes/docker-model-runner-models/_data/blobs/sha256/bf6f20a603055433b4b998119e17928fc4a89b35c42855dd7eada105058cae0a > /home/learner/lab/models/smollm2.gguf
  printf 'Apache License 2.0\nhttps://www.apache.org/licenses/LICENSE-2.0\n' > /home/learner/lab/models/LICENSE
checks:
  - name: The registry holds the model with its GGUF file and license
    run: |
      r=$(docker inspect docker-model-runner --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')
      crane manifest --insecure "$r:5000/lab/smollm2:1k" 2>/dev/null | jq -r '[.config.mediaType, (.layers[].mediaType)] | join(" ")'
    expect: application/vnd.docker.ai.model.config.v0.1+json application/vnd.docker.ai.gguf.v3 application/vnd.docker.ai.license
  - name: Its default context is 1024
    run: |
      r=$(docker inspect docker-model-runner --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')
      crane config --insecure "$r:5000/lab/smollm2:1k" 2>/dev/null | jq -r .config.context_size
    expect: "1024"
  - name: The runner pulled it from the registry
    run: docker model logs 2>&1 | grep -c 'pulling from remote.*reference=localhost:5000/lab/smollm2:1k'
    match: '[1-9][0-9]*'
  - name: Only the registry's tag is left, and it loaded with its context
    run: |
      docker model ls --json | jq -r '[.[].tags[] | select(test("smollm2:1k"))] | join(" ")'
      docker model logs 2>&1 | grep 'backend args' | tail -1 | grep -o -- '--ctx-size [0-9]*'
    expect: |
      localhost:5000/lab/smollm2:1k
      --ctx-size 1024
solution: |
  docker model package --gguf /home/learner/lab/models/smollm2.gguf --license /home/learner/lab/models/LICENSE --context-size 1024 lab/smollm2:1k
  docker model tag lab/smollm2:1k localhost:5000/lab/smollm2:1k
  docker model push localhost:5000/lab/smollm2:1k >/dev/null
  docker model rm lab/smollm2:1k localhost:5000/lab/smollm2:1k
  docker model pull localhost:5000/lab/smollm2:1k
  docker model run localhost:5000/lab/smollm2:1k 'Say ok.' </dev/null
```

```mistakes Common mistakes
- **A relative path.** `package` refuses it: "GGUF path must be absolute." Use `"$(pwd)/model.gguf"`.
- **Pushing with `docker model push` to a registry only your machine can see.** The runner pushes, from its own network; `package --push` runs where you type.
- **Expecting plain HTTP to anything but localhost.** The runner uses HTTPS for every other registry address.
- **Trusting `--from`'s success message.** Without `--context-size`, or with `--push`, v1.2.6 creates nothing. Check `docker model ls` or the registry.
- **Reading `docker model df` as disk used.** It counts every model's size; variants and re-tags share one blob.
- **Expecting a byte-identical artifact from the same file.** The config records its creation time, so each packaging has a new digest; pin the digest you pushed.
- **Forgetting the license.** A model shared without one leaves its users guessing; `--license` puts it in the artifact.
```
