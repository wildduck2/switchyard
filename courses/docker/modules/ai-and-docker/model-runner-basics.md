---
id: model-runner-basics
title: Model Runner basics
summary: "Docker Model Runner pulls AI models from registries like images and serves them on a local API. Install it on an Engine, read the container it runs, find and pull a small language model, look inside the store it keeps, ask the model questions three ways, and tag, remove and unload models as you would images."
minutes: 28
objectives:
  - Explain what Model Runner is, where it runs on Docker Desktop and on Docker Engine, and what each platform needs
  - Install the runner on an Engine and read its container, port, volume and health check
  - Search for, pull, list, inspect and remove models, and read what the store keeps on disk
  - Run a model with a prompt, from standard input, interactively and in the background, and unload it
sources:
  - title: Docker Model Runner
    url: https://docs.docker.com/ai/model-runner/
  - title: Get started with DMR
    url: https://docs.docker.com/ai/model-runner/get-started/
  - title: docker model
    url: https://docs.docker.com/reference/cli/docker/model/
resources:
  - title: "docker model run"
    url: https://docs.docker.com/reference/cli/docker/model/run/
    kind: reference
    note: "One-time prompts, chat mode and --detach."
  - title: "docker model pull"
    url: https://docs.docker.com/reference/cli/docker/model/pull/
    kind: reference
    note: "Pulling from Docker Hub and Hugging Face, and the quantization Hugging Face pulls pick."
  - title: "docker model install-runner"
    url: https://docs.docker.com/reference/cli/docker/model/install-runner/
    kind: reference
    note: "Every option of the runner container on Docker Engine: GPU, host, port, TLS."
  - title: "The ai namespace on Docker Hub"
    url: https://hub.docker.com/u/ai
    kind: tool
    note: "Docker's curated models, each with its variants as tags."
  - title: "docker/model-runner on GitHub"
    url: https://github.com/docker/model-runner
    kind: tool
    note: "The runner's source, and where to report bugs."
---

## What Model Runner is

Docker Model Runner (DMR) runs AI models the way Docker runs images. From the docs:

> Models are pulled from Docker Hub, an OCI-compliant registry, or Hugging Face the first time you use them and are stored locally. They load into memory only at runtime when a request is made, and unload when not in use to optimize resources. (from the docs)

A model is an OCI artifact, pushed and pulled with the same registries as images. Once it is pulled, Model Runner serves it on an HTTP API that speaks the OpenAI, Anthropic and Ollama dialects, so an application written for any of those can call a local model instead (this module's next lesson does exactly that).

Behind the API sits an **inference engine**, the program that loads the model's weights and generates text. The docs list three:

| Engine | Best for (from the docs) | Model format |
| --- | --- | --- |
| llama.cpp | Local development, resource efficiency | GGUF (quantized) |
| vLLM | Production, high throughput | Safetensors |
| Diffusers | Image generation (Stable Diffusion) | Safetensors |

llama.cpp is the default and runs everywhere, on CPUs as well as GPUs. vLLM and Diffusers need NVIDIA GPUs. This lesson and the next ones use llama.cpp on the sandbox's CPUs; the third lesson covers the engines and how to choose.

## Where it runs

Model Runner has the same CLI, `docker model`, on both Docker Desktop and Docker Engine, but runs differently underneath.

**On Docker Desktop**, it is part of Desktop and off by default. It is turned on in **Settings › AI › Enable Docker Model Runner**, which has three more settings:

- **Enable GPU-backed inference**, shown on Windows with a supported NVIDIA GPU.
- **Enable host-side TCP support** with a **Port**. Without it, the API is reachable through Docker's socket and from containers, but not on a TCP port on the host.
- **CORS Allows Origins**: the web origins, such as `http://localhost:3131`, allowed to call the API from a browser.

The same switch exists on the command line, `docker desktop enable model-runner`, with `--tcp` for the port and `--cors` for the origins. On macOS and Windows the engines run as host processes, not in a container, so that they can reach the GPU; the docs say Desktop sandboxes them with seatbelt (`sandbox-exec`) on macOS and Job Objects on Windows. Here is a Mac with Desktop running and Model Runner off:

```console runnable
$ docker model version
Client:
 Version:    v1.2.6
 OS/Arch:    darwin/arm64

Server:
 Version:    (not reachable)
 Engine:     Docker Desktop
$ docker model status
Docker Model Runner is not running

What's next:
    Enable Docker Model Runner via the CLI → docker desktop enable model-runner
    Enable Docker Model Runner via the GUI → Go to Settings->AI->Enable Docker Model Runner
```

The client is the `docker-model` CLI plugin, v1.2.6, which Desktop ships. There is no server to report until the feature is on.

**On Docker Engine** (Linux only), the plugin is a package, `docker-model-plugin`, from Docker's apt and dnf repositories, and the runner is a container, `docker-model-runner`, that the plugin creates. The engines run inside that container, and the docs call it the isolation boundary.

```diagram model-runner
```

What each platform supports, from the docs:

| Platform | Supported |
| --- | --- |
| Windows amd64 | NVIDIA GPUs with drivers 576.57 or later |
| Windows arm64 | Qualcomm Adreno GPUs (6xx and later) through OpenCL |
| macOS | Apple Silicon |
| Linux (Engine only) | CPU, NVIDIA (CUDA), AMD (ROCm) and Vulkan; NVIDIA driver 575.57.08 or later for NVIDIA GPUs |

This sandbox is a Linux node with Docker Engine: the plugin is installed, and the model runs on the node's CPUs.

> If `docker model` answers `docker: 'model' is not a docker command`, Docker cannot find the plugin. The docs' fix on a Mac is a symlink from Desktop's copy into your own plugin folder: `ln -s /Applications/Docker.app/Contents/Resources/cli-plugins/docker-model ~/.docker/cli-plugins/docker-model`.

```quiz
id: runner-where-engines-live
question: "Where do the inference engines actually run on Docker Desktop for Mac, and where on Docker Engine for Linux?"
options:
  - text: "Host processes on macOS - so they can reach the GPU, sandboxed with seatbelt - and inside the `docker-model-runner` container on an Engine, which the docs call the isolation boundary"
    correct: true
  - text: "In a container on both, since the CLI is the same"
    why: "The CLI is identical; what sits under it is not. On macOS and Windows the engines are host processes."
  - text: "Host processes on both, because an engine needs direct device access either way"
    why: "On an Engine the plugin creates a container and the engines run in it."
  - text: "In Desktop's VM on macOS and as a systemd service on Linux"
    why: "Neither: the point of a host process on macOS is reaching the GPU, which the VM could not do."
explain: "The reason is hardware access, and the price is a weaker boundary - hence seatbelt (`sandbox-exec`) on macOS and Job Objects on Windows. Note also that Model Runner is off by default on Desktop, and **Enable host-side TCP support** is separate: without it the API is still reachable through Docker's socket and from containers, just not on a TCP port on the host."
```

## The runner container

On an Engine, the first `docker model` command that needs the runner installs it: the reference says `install-runner` "runs implicitly when a docker model command is executed". Here a `docker model ls` on a node with no runner:

```console runnable
$ docker model ls
latest: Pulling from docker/model-runner
Digest: sha256:5bdc2bac71c1b70453f7dec5b527031bc6d8d99b8d1b2a10a8bcca073ae257a3
Status: Image is up to date for docker/model-runner:latest
Successfully pulled docker/model-runner:latest
Warning: render group not found, skipping group addition
Starting model runner container docker-model-runner...
MODEL NAME           PARAMETERS  QUANTIZATION    ARCHITECTURE  MODEL ID      CREATED        CONTEXT  SIZE
…
```

- **Pulling from docker/model-runner**: the runner image, `docker/model-runner:latest`, 4.02 GB here because it carries llama.cpp and its libraries. Here it was already on the node, so the pull only checked the digest.
- **render group not found**: on Linux, the `render` group owns GPU devices such as `/dev/dri/renderD128`, and the plugin tries to add the container to it. The node has no such group and no GPU, so it skips that step.
- Then the container starts, and the command that asked for it runs.

`docker model version` now has a server to talk to, and `docker model status` lists the engines:

```console runnable
$ docker model version
Client:
 Version:    v1.2.6
 OS/Arch:    linux/arm64

Server:
 Version:    v1.2.8
 Engine:     Docker Engine
$ docker model status
Docker Model Runner is running

BACKEND    STATUS         DETAILS
llama.cpp  Running        llama.cpp 72874f559
diffusers  Not Installed
mlx        Not Installed  only supported on Apple Silicon
sglang     Not Installed  package not installed
vllm       Not Installed  binary not found
```

Only llama.cpp is present, at build `72874f559`. The runner also knows two engines the docs do not describe: MLX, Apple's machine-learning framework, which it says runs only on Apple Silicon, and SGLang, another inference server, whose Python package is missing. `--json` gives the same and the API's addresses:

```console runnable
$ docker model status --json
{"running":true,"backends":{"diffusers":"Not Installed","llama.cpp":"Running: llama.cpp 72874f559","mlx":"Not Installed: only supported on Apple Silicon","sglang":"Not Installed: package not installed","vllm":"Not Installed: binary not found"},"kind":"Docker Engine","endpoint":"http://172.17.0.1:12434/v1/","endpointHost":"http://127.0.0.1:12434/v1/"}
```

`endpointHost` is the address for programs on the host, and `endpoint` the one for containers: `172.17.0.1` is the default bridge's gateway, the host as containers see it. The runner is a container like any other, so read it the usual way:

```console runnable
$ docker inspect docker-model-runner --format '{{json .Config.Env}}' | jq .
[
  "MODEL_RUNNER_PORT=12434",
  "MODEL_RUNNER_ENVIRONMENT=moby",
  "MODEL_RUNNER_REGISTRY_MIRRORS=http://172.19.0.2:5000",
  "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
  "LLAMA_ARG_HOST=0.0.0.0",
  "MODEL_RUNNER_SOCK=/var/run/model-runner/model-runner.sock",
  "LLAMA_SERVER_PATH=/app",
  "LD_LIBRARY_PATH=/app",
  "HOME=/home/modelrunner",
  "MODELS_PATH=/models"
]
$ docker inspect docker-model-runner --format '{{json .HostConfig.PortBindings}}{{println}}{{json .HostConfig.RestartPolicy}}{{println}}{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{println}}{{end}}{{json .Config.Healthcheck}}'
{"12434/tcp":[{"HostIp":"127.0.0.1","HostPort":"12434"},{"HostIp":"172.17.0.1","HostPort":"12434"}]}
{"Name":"always","MaximumRetryCount":0}
volume docker-model-runner-models /models
{"Test":["CMD-SHELL","curl -f \"http://localhost:${MODEL_RUNNER_PORT}/engines/status\" || exit 1"],"Interval":30000000000,"Timeout":10000000000,"StartPeriod":10000000000,"Retries":3}
```

- **`MODEL_RUNNER_PORT=12434`**: the API's port, the default on Engine (`--port` changes it).
- **`MODEL_RUNNER_ENVIRONMENT=moby`**: the runner knows it runs on Docker Engine (Moby is the Engine's open-source project).
- **`MODEL_RUNNER_REGISTRY_MIRRORS`**: set by this sandbox, not by default. The runner pulls models itself, so it never goes through the Engine's registry mirror; this variable, found in the runner's source rather than the docs, points it at the sandbox's cache of Docker Hub. The plugin copies it from your shell when it creates the container.
- **`LLAMA_SERVER_PATH=/app`**: where llama.cpp's `llama-server` lives. **`MODELS_PATH=/models`**: where the store is.
- **Ports**: published on `127.0.0.1` for the host, and on `172.17.0.1` for containers on the default bridge. Nothing listens on other addresses: `--host` (default `127.0.0.1`) changes the first.
- **Restart policy `always`**: the runner comes back when the Engine restarts.
- **A named volume, `docker-model-runner-models`, at `/models`**: the models outlive the container.
- **The health check** asks the API's `/engines/status` every 30 s.

`docker model install-runner` takes options for all of this: `--gpu` (`auto` by default; `none`, `cuda`, `rocm`, `musa` or `cann`), `--backend` (`llama.cpp`, `vllm` or `diffusers`), `--host`, `--port`, `--tls` with `--tls-port` (12444), `--tls-cert` and `--tls-key`, `--proxy-cert` for a proxy that inspects TLS, `--debug`, and `--do-not-track`. Run it on its own and, when a runner is already running, it changes nothing:

```console runnable
$ docker model install-runner
Model Runner container docker-model-runner (c0880894a7c2) is already running
```

The rest of the runner's lifecycle is in the third lesson.

## Finding a model

`docker model search` looks in Docker Hub's `ai/` namespace and on Hugging Face (`--source` picks one, `all` by default; `-n` or `--limit` caps the results at 32 by default; `--json` for scripts):

```console runnable
$ docker model search --source=dockerhub --limit 8 embed
NAME                                 DESCRIPTION                                         BACKEND    SIZE      DOWNLOADS  STARS  SOURCE
ai/qwen3-embedding                                                                       llama.cpp  4.68GB    78.9K      1      Docker Hub
ai/embeddinggemma                                                                        llama.cpp  328.58MB  70.4K      3      Docker Hub
ai/nomic-embed-text-v1.5             Nomic Embed Text v1 is an open‑source, fully ...    llama.cpp  274.30MB  58.3K      4      Docker Hub
ai/granite-embedding-multilingual    Granite Embedding Multilingual is a 278 million...  llama.cpp  562.79MB  48.1K      4      Docker Hub
ai/mxbai-embed-large                 mxbai-embed-large-v1 is a top English embed mod...  llama.cpp  670.54MB  48.0K      3      Docker Hub
ai/qwen3-embedding-vllm              Qwen3 Embedding: multilingual models for advanc...  vllm       8.06GB    41.0K      2      Docker Hub
ai/embeddinggemma-vllm               Embedding Gemma is a state-of-the-art text embe...  vllm       1.27GB    38.8K      1      Docker Hub
ai/snowflake-arctic-embed-l-v2-vllm  Snowflake’s Arctic-Embed v2.0 boosts multilin...    vllm       2.29GB    18.2K      0      Docker Hub
```

**BACKEND** says which engine can run it: the `-vllm` repositories hold Safetensors for vLLM, the others GGUF for llama.cpp. On Hugging Face, the search shows models in both formats:

```console runnable
$ docker model search smollm2
NAME                                                      DESCRIPTION                                         BACKEND    SIZE      DOWNLOADS  STARS  SOURCE
ai/smollm2                                                                                                    llama.cpp  270.60MB  781.1K     39     Docker Hub
ai/smollm2-vllm                                           SmolVLM: lightweight multimodal model for video...  vllm       272.53MB  32.3K      2      Docker Hub
hf.co/HuggingFaceTB/SmolLM2-135M                          text-generation, llama                              vllm       269.06MB  1.8M       236    HuggingFace
…
hf.co/HuggingFaceTB/SmolLM2-360M-Instruct-GGUF            llama-cpp, base_model:huggingfacetb/smollm2-360...  llama.cpp  386.40MB  11.1K      56     HuggingFace
…
```

(29 more Hugging Face rows cut.) A Hugging Face repository is named `hf.co/<owner>/<repository>`; its SIZE adds up every file in it, which for a GGUF repository is often a dozen quantizations of one model.

A model's **tag** names the variant. Docker Hub's `ai/smollm2` has tags such as `360M-Q4_K_M`:

- **360M**: about 360 million parameters, the numbers the model learned. More parameters usually means better answers and more memory.
- **Q4_K_M**: the quantization, how the weights are stored. `Q4` is about 4 bits per weight instead of 16; `K_M` is llama.cpp's "K-quant, medium" scheme. Fewer bits means a smaller, faster model and slightly worse answers.

`ai/smollm2` with no tag means `latest`, whichever variant Docker chose for it. On Hugging Face, the pull reference says (from the docs): "If no tag is specified, the command tries to pull the `Q4_K_M` version of the model. If `Q4_K_M` doesn't exist, the command pulls the first GGUF found in the **Files** view", and a tag picks one, as in `hf.co/bartowski/Llama-3.2-1B-Instruct-GGUF:Q4_K_S`.

## Pulling

```console runnable
$ time docker model pull ai/smollm2:360M-Q4_K_M
Downloaded 3.67kB of 270.60MB
Downloaded 11.36kB of 270.60MB
Downloaded 15.02kB of 270.60MB
Downloaded 4.24MB of 270.60MB
…
Downloaded 268.12MB of 270.60MB
Downloaded 270.60MB of 270.60MB
Model pulled successfully

real	0m3.103s
user	0m0.086s
sys	0m0.027s
```

(86 progress lines cut.) Three seconds, because it came from the sandbox's cache; the same pull straight from Docker Hub took 79 s. Pull it again and nothing moves:

```console runnable
$ docker model pull ai/smollm2:360M-Q4_K_M
Using cached model: 256.35 MiB
```

Note the two sizes: 270.60 MB and 256.35 MiB are the same bytes, in powers of ten and of two.

## Listing and inspecting

```console runnable
$ docker model ls
MODEL NAME           PARAMETERS  QUANTIZATION    ARCHITECTURE  MODEL ID      CREATED        CONTEXT  SIZE
smollm2:360M-Q4_K_M  361.82 M    IQ2_XXS/Q4_K_M  llama         354bf30d0aa3  18 months ago           256.35 MiB
```

- **MODEL NAME** drops `ai/` (and `docker.io/`), as `docker images` would not.
- **PARAMETERS**: 361.82 million, read from the GGUF file.
- **QUANTIZATION** `IQ2_XXS/Q4_K_M`: the file mixes schemes, as most quantized files do; `Q4_K_M` is the one it is sold as.
- **ARCHITECTURE** `llama`: the network's design, which the engine must support.
- **MODEL ID**: the first 12 hex digits of the model's manifest digest.
- **CREATED**: when the artifact was packaged, not when you pulled it.
- **CONTEXT**: empty, because the artifact sets no context size. The fourth lesson packages one that does.

`docker model list` is the same command. `-q` prints only IDs, `--json` everything, and `--openai` the list in the OpenAI API's shape (the next lesson's `/models` endpoint):

```console runnable
$ docker model ls -q
354bf30d0aa3
$ docker model list --json
[
    {
        "id": "sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9",
        "tags": [
            "docker.io/ai/smollm2:360M-Q4_K_M"
        ],
        "created": 1742816981,
        "config": {
            "format": "gguf",
            "quantization": "IQ2_XXS/Q4_K_M",
            "parameters": "361.82 M",
            "architecture": "llama",
            "size": "256.35 MiB"
        }
    }
]
$ docker model ls --openai
{
    "object": "list",
    "data": [
        {
            "id": "docker.io/ai/smollm2:360M-Q4_K_M",
            "object": "model",
            "created": 1742816981,
            "owned_by": "docker",
            "dmr": {
                "architecture": "llama",
                "parameters": "361.82 M",
                "quantization": "IQ2_XXS/Q4_K_M",
                "size": "256.35 MiB"
            }
        }
    ]
}
```

Tags are stored in full, `docker.io/ai/…`, which matters when you filter them with `jq`. `docker model inspect` prints one model's JSON (the same object as in `--json`), and `docker model show` the same for people:

```console runnable
$ docker model show ai/smollm2:360M-Q4_K_M
Model:       sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9
Tags:        docker.io/ai/smollm2:360M-Q4_K_M
Created:     2025-03-24T11:49:41Z

Format:       gguf
Architecture: llama
Parameters:   361.82 M
Size:         256.35 MiB
Quantization: IQ2_XXS/Q4_K_M
```

Both take `-r` or `--remote` to ask the registry about a model you have not pulled, and `show` then adds the context size and the GGUF file's metadata:

```console runnable
$ docker model show --remote ai/nomic-embed-text-v1.5
Model:       sha256:653017dd060f5cd345118ff90382ceb213d383de2887820d2f303893d32ef40d
Created:     2026-05-15T14:07:00Z

Format:       gguf
Architecture: nomic-bert
Parameters:   136.73M
Size:         260.86MiB
Quantization: MOSTLY_F16
Context Size: 2048

GGUF Metadata:
  general.name: nomic-embed-text-v1.5
  nomic-bert.attention.head_count: 12
  nomic-bert.block_count: 12
  nomic-bert.embedding_length: 768
  …
  nomic-bert.context_length: 2048
  …
```

(14 more metadata keys cut.) A name that does not exist gives an unhelpful error: `docker model show --remote ai/all-minilm` answered `failed to list models: 500 Internal Server Error`, because the Hub has no `ai/all-minilm`, only `ai/all-minilm-l6-v2-vllm`. `docker model df` shows the disk used:

```console runnable
$ docker model df
TYPE              SIZE
Models            270.60MB
Inference engine  90.45MB
```

## What the store holds

The store is the volume, and it is laid out like an OCI image store:

```console runnable
$ sudo find /var/lib/docker/volumes/docker-model-runner-models/_data -maxdepth 5
/var/lib/docker/volumes/docker-model-runner-models/_data
/var/lib/docker/volumes/docker-model-runner-models/_data/layout.json
/var/lib/docker/volumes/docker-model-runner-models/_data/bundles
…/bundles/sha256
…/bundles/sha256/354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9
…/bundles/sha256/354bf30d…/config.json
…/bundles/sha256/354bf30d…/model
…/bundles/sha256/354bf30d…/model/model.gguf
/var/lib/docker/volumes/docker-model-runner-models/_data/models.json
/var/lib/docker/volumes/docker-model-runner-models/_data/blobs
…/blobs/sha256
…/blobs/sha256/bf6f20a603055433b4b998119e17928fc4a89b35c42855dd7eada105058cae0a
…/blobs/sha256/cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30
…/blobs/sha256/32aaa72e00e9a79d38786abd1e37388e7f01181a0f1bdf23efff6433c12f88bf
/var/lib/docker/volumes/docker-model-runner-models/_data/manifests
…/manifests/sha256
…/manifests/sha256/354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9
```

The manifest is an ordinary OCI image manifest with the model's own media types:

```console runnable
$ sudo sh -c 'jq . /var/lib/docker/volumes/docker-model-runner-models/_data/manifests/sha256/354bf30d*'
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.docker.ai.model.config.v0.1+json",
    "size": 375,
    "digest": "sha256:32aaa72e00e9a79d38786abd1e37388e7f01181a0f1bdf23efff6433c12f88bf"
  },
  "layers": [
    {
      "mediaType": "application/vnd.docker.ai.gguf.v3",
      "size": 270590624,
      "digest": "sha256:bf6f20a603055433b4b998119e17928fc4a89b35c42855dd7eada105058cae0a"
    },
    {
      "mediaType": "application/vnd.docker.ai.license",
      "size": 11358,
      "digest": "sha256:cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
    }
  ]
}
```

- **The config**, `application/vnd.docker.ai.model.config.v0.1+json`, is the 375-byte blob that `ls` and `inspect` read: `format`, `quantization`, `parameters`, `architecture` and `size`, the `created` time, and the layers' digests as `diff_ids`.
- **The GGUF layer**, `application/vnd.docker.ai.gguf.v3`: the weights, 270,590,624 bytes, one file whose first four bytes are the letters `GGUF`.
- **The license layer**, `application/vnd.docker.ai.license`: here the Apache License 2.0, as text.

`models.json` maps each model's ID to its tags and blobs. `bundles` appears the first time the model loads: it is what the engine reads, a `config.json` and `model/model.gguf`. That file is a hard link to the GGUF blob (`ls -l` shows a link count of 2), so the bundle costs no space. The files belong to UID 994, the runner's `modelrunner` user.

```quiz
id: runner-bundle-hardlink
question: "A model's weights appear twice in the store: as a blob under `blobs/sha256/` and as `model/model.gguf` in its bundle. Does a loaded model cost twice the disk?"
options:
  - text: "No: `ls -l` shows a link count of 2, so the bundle's file is a hard link to the blob and costs no extra space"
    correct: true
  - text: "Yes - the bundle is a decompressed copy the engine can mmap, which the blob is not"
    why: "A GGUF layer is not compressed, and the bundle file is the same inode as the blob."
  - text: "No, because the bundle is a symlink into the blobs directory"
    why: "Close, but it is a hard link - which is why the link count rather than a target is what shows it."
  - text: "Yes, until the next `docker model prune` removes the duplicate"
    why: "There is no duplicate to remove."
explain: "`bundles` appears the first time a model loads, and it is what the engine reads: a `config.json` and `model/model.gguf`. The files belong to UID 994, the runner's `modelrunner` user, which is why they are not yours to edit from the node."
```

```quiz
id: runner-model-manifest
question: "`jq` on a model's manifest shows `application/vnd.oci.image.manifest.v1+json` with a config and two layers. What follows from that?"
options:
  - text: "A model is an ordinary OCI artifact - only the media types are Docker's own - so any OCI registry can store and serve one"
    correct: true
  - text: "The model is packaged inside a runnable container image, which the runner starts"
    why: "The layers are weights and a licence, not a filesystem. Nothing in there is runnable."
  - text: "It is an OCI manifest in name only, since the Docker AI media types make it unreadable to a normal registry"
    why: "A registry stores blobs by digest and does not interpret media types; that is exactly why this works."
  - text: "The manifest is converted to a container image on pull"
    why: "No conversion happens - it is already an OCI manifest."
explain: "The three parts: a 375-byte config of type `application/vnd.docker.ai.model.config.v0.1+json`, holding the `format`, `quantization`, `parameters`, `architecture` and `size` that `ls` and `inspect` print; an `application/vnd.docker.ai.gguf.v3` layer of 270,590,624 bytes whose first four bytes are the letters `GGUF`; and an `application/vnd.docker.ai.license` layer, here the Apache License 2.0 as text."
```

## Running a model

`docker model run MODEL PROMPT` sends one prompt and prints the answer:

```console runnable
$ time docker model run ai/smollm2:360M-Q4_K_M 'What is the capital of France? Answer in one word.'
Ottawa

real	0m2.215s
```

Two seconds, including loading the model into memory. The answer is wrong: a 360-million-parameter model is small enough to run anywhere and to be confidently mistaken. It is the right model for learning the tools, not for answers.

Without a prompt argument, `run` reads its standard input. When that input is a terminal, it opens a chat, which `/bye` ends (from the docs):

```console
docker model run ai/smollm2
> Hi
Hi there! It's SmolLM, AI assistant. How can I help you today?
> /bye
```

When the input is a pipe or a file, it reads to the end and sends everything as **one** prompt:

```console runnable
$ echo 'Containers share the host kernel. Say that in five words.' | docker model run ai/smollm2:360M-Q4_K_M
Containers share the host kernel, and they are lightweight containers that use the host kernel for resource allocation. They can be isolated from the host kernel and share the same IPC and memory spaces as the host.
$ printf 'What is 2+2? Answer with one number.\n/bye\n' | docker model run ai/smollm2:360M-Q4_K_M
2 + 2 = 4
```

The second input was two lines, and the model got both as one message, `/bye` included, which the recorded request (below) shows. The same happens to `docker model run MODEL 'prompt'` in a script whose standard input is not a terminal: give it `</dev/null` so it does not wait for, or swallow, what the script meant for something else.

The first run loaded the model; it stays in memory for a while. `docker model ps` lists what is loaded:

```console runnable
$ docker model ps
MODEL NAME           BACKEND    MODE        UNTIL
smollm2:360m-q4_k_m  llama.cpp  completion  4 minutes from now
```

- **BACKEND**: the engine running it.
- **MODE**: `completion`, for generating text. A model loaded to make embeddings shows `embedding` (next lesson).
- **UNTIL**: when it will be unloaded if nothing uses it. The run reference says a model stays "until another model is requested, or until a pre-defined inactivity timeout is reached (currently 5 minutes)", and every request starts the clock again. The third lesson changes it.

The runner's log shows what loading meant: the engine started with the file from the bundle, and chose its own context size:

```console runnable
$ docker model logs | grep -E 'backend args|n_ctx_slot|model loaded'
time=2026-09-29T00:45:56.726Z level=INFO msg="backend args" backend=llama.cpp args="[-ngl 999 --metrics --threads 2 --model /models/bundles/sha256/354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9/model/model.gguf --host inference-runner-0.sock --jinja]"
time=2026-09-29T00:45:58.384Z level=INFO msg="0.01.641.968 I srv    load_model: initializing, n_slots = 4, n_ctx_slot = 8192, kv_unified = 'true'"
time=2026-09-29T00:45:58.397Z level=INFO msg="0.01.655.593 I srv  llama_server: model loaded"
```

- **`-ngl 999`**: put up to 999 layers on the GPU, that is, all of them. There is no GPU here, and the next log line warns that the option is ignored.
- **`--threads 2`**: the node's two CPUs.
- **`--host inference-runner-0.sock`**: `llama-server` listens on a Unix socket inside the container; only the runner's API, on port 12434, talks to it.
- **`--jinja`**: use the chat template stored in the GGUF file to turn messages into the text the model was trained on.
- **`n_slots = 4, n_ctx_slot = 8192`**: four requests can run at once, each with a context of 8,192 tokens, the model's own trained length, because nothing asked for another.

`docker model logs` takes `-f` to follow and `--no-engines` to leave out the engines' lines.

`docker model run -d` (`--detach`) loads a model without asking it anything, so the first real request does not wait for the load; the docs call it pre-loading. `docker model unload` (alias `stop`) frees the memory without deleting anything, for one or more models, or all with `--all`; `--backend` targets one engine:

```console runnable
$ docker model unload ai/smollm2:360M-Q4_K_M
Unloaded 1 model(s).
$ docker model ps
MODEL NAME  BACKEND  MODE  UNTIL
$ docker model run -d ai/smollm2:360M-Q4_K_M
$ docker model ps
MODEL NAME           BACKEND    MODE        UNTIL
smollm2:360m-q4_k_m  llama.cpp  completion  4 minutes from now
```

You never have to `run` a model before calling it through the API: from the reference, Model Runner "transparently loads the requested model on-demand, assuming it has been pulled and is locally available". `run` also takes `--color` (`auto`, `yes` or `no`), `--debug`, `--openaiurl` to chat with another OpenAI-compatible server instead, and `--websearch` to give the chat a web search tool.

```quiz
id: pipe-prompt
question: "A script runs `printf 'Hi\\nWhat is Docker?\\n' | docker model run ai/smollm2`. What does the model receive?"
options:
  - text: "One message holding both lines"
    correct: true
  - text: "Two messages, as in a chat, and two answers"
    why: "Only a terminal gets chat mode. Piped input is read to the end and sent once."
  - text: "Nothing: run needs the prompt as an argument"
    why: "Without an argument, run reads standard input."
  - text: "Only the first line; the rest is discarded"
    why: "The recorded request shows every line in one message's content."
explain: "`docker model requests` shows the one request, with `\\n` between the lines. For separate prompts, run the command once for each."
```

## Requests

The runner records each request and response for every loaded model. `docker model requests` prints them as JSON:

```console runnable
$ docker model requests --model ai/smollm2:360M-Q4_K_M | jq -r '.[0].records[] | .request'
{"messages":[{"content":"What is the capital of France? Answer in one word.","role":"user"}],"model":"ai/smollm2:360M-Q4_K_M","stream":true}
{"messages":[{"content":"Containers share the host kernel. Say that in five words.","role":"user"}],"model":"ai/smollm2:360M-Q4_K_M","stream":true}
{"messages":[{"content":"What is 2+2? Answer with one number.\n/bye","role":"user"}],"model":"ai/smollm2:360M-Q4_K_M","stream":true}
```

So `docker model run` is a client of the OpenAI-style chat API, with `stream: true`. A whole record, with the response cut:

```json
{"id":"sha256:354bf30d…_1790642827844782298","model":"ai/smollm2:360M-Q4_K_M","method":"POST","url":"/engines/v1/chat/completions","request":"{…}","response":"{\"choices\":[…],\"system_fingerprint\":\"b9879-72874f559\",\"timings\":{\"predicted_n\":3,\"predicted_per_second\":75.8…,\"prompt_n\":45,\"prompt_per_second\":89.4…}}","timestamp":1790642827,"status_code":200,"user_agent":"docker-model-cli/v1.2.6"}
```

`url` is the endpoint called, `timings` how many tokens the prompt had (`prompt_n`) and the answer produced (`predicted_n`) and how fast, and `system_fingerprint` the llama.cpp build. `-f` (`--follow`) streams new requests, and `--include-existing` with it prints the old ones first. On Desktop, the **Models › Requests** tab shows the same records; the docs suggest it for checking how much of the context a request uses, and for seeing exactly what a framework sends. The records of a model go when it is unloaded.

## Tagging and removing

`docker model tag` gives a model another name, as `docker tag` does for images:

```console runnable
$ docker model tag ai/smollm2:360M-Q4_K_M lab/smollm2:v1
Model "ai/smollm2:360M-Q4_K_M" tagged successfully with "lab/smollm2:v1"
$ docker model ls
MODEL NAME           PARAMETERS  QUANTIZATION    ARCHITECTURE  MODEL ID      CREATED        CONTEXT  SIZE
lab/smollm2:v1       361.82 M    IQ2_XXS/Q4_K_M  llama         354bf30d0aa3  18 months ago           256.35 MiB
smollm2:360M-Q4_K_M  361.82 M    IQ2_XXS/Q4_K_M  llama         354bf30d0aa3  18 months ago           256.35 MiB
```

One model, one ID, two names. `docker model rm` removes a name; the model goes with its last one:

```console runnable
$ docker model rm lab/smollm2:v1
Untagged: docker.io/lab/smollm2:v1
$ docker model rm ai/smollm2:360M-Q4_K_M
Untagged: docker.io/ai/smollm2:360M-Q4_K_M
Deleted: sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9
```

`rm` does not check whether a model is loaded. Removed while loaded, it stays in memory until it is unloaded:

```console runnable
$ docker model run -d ai/smollm2:360M-Q4_K_M; docker model rm ai/smollm2:360M-Q4_K_M
Untagged: docker.io/ai/smollm2:360M-Q4_K_M
Deleted: sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9
$ docker model ps; docker model ls
MODEL NAME           BACKEND    MODE        UNTIL
smollm2:360m-q4_k_m  llama.cpp  completion  4 minutes from now
MODEL NAME  PARAMETERS  QUANTIZATION  ARCHITECTURE  MODEL ID  CREATED  CONTEXT  SIZE
```

`docker model purge` removes every model, after asking; `-f` skips the question:

```console runnable
$ docker model purge </dev/null
WARNING! This will remove the entire models directory.
Are you sure you want to continue? [y/N] EOF
```

With no answer, nothing was removed.

```command
id: preload
question: "Load ai/smollm2:360M-Q4_K_M into memory without asking it anything."
accept:
  - docker model run -d ai/smollm2:360M-Q4_K_M
  - docker model run --detach ai/smollm2:360M-Q4_K_M
pattern: '^docker model run (-d|--detach) ai/smollm2:360M-Q4_K_M$'
placeholder: docker model …
```

```task
id: pull-and-load
title: Pull and load a model
goal: |
  Model Runner is installed on this node, with no models. Pull `ai/smollm2:360M-Q4_K_M` from Docker Hub and load it into memory, ready for requests, with the engine it needs.
hints:
  - "`docker model pull` takes the full reference, tag included."
  - "Any prompt loads a model; `docker model run -d` loads it without one."
  - "`docker model ps` lists what is loaded, with its backend and mode."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model unload --all >/dev/null 2>&1
  docker model purge -f >/dev/null 2>&1 || true
checks:
  - name: ai/smollm2:360M-Q4_K_M is in the store
    run: docker model ls --json | jq -r '.[].tags[]' | grep -cx 'docker.io/ai/smollm2:360M-Q4_K_M'
    expect: "1"
  - name: It is loaded by llama.cpp, for completions
    run: docker model ps | awk 'NR > 1 {print $1, $2, $3}'
    expect: smollm2:360m-q4_k_m llama.cpp completion
solution: |
  docker model pull ai/smollm2:360M-Q4_K_M
  docker model run -d ai/smollm2:360M-Q4_K_M
  docker model ps
```

```task
id: rename-model
title: One model under a new name
goal: |
  The team wants its apps to use `lab/smollm2:tiny`, so that changing the model later means retagging, not editing every app. Give the model you pulled that name, and remove its `ai/` name, so that `lab/smollm2:tiny` is its only tag. The model itself, ID `354bf30d0aa3`, must stay.
hints:
  - "`docker model tag SOURCE TARGET` adds a name."
  - "`docker model rm` on one of two names only untags."
  - "`docker model ls --json | jq -r '.[].tags[]'` lists every tag in full."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  docker model rm lab/smollm2:tiny >/dev/null 2>&1 || true
checks:
  - name: lab/smollm2:tiny is the only tag
    run: docker model ls --json | jq -r '[.[].tags[]] | join(" ")'
    expect: docker.io/lab/smollm2:tiny
  - name: It is still model 354bf30d0aa3
    run: docker model ls -q
    expect: 354bf30d0aa3
solution: |
  docker model tag ai/smollm2:360M-Q4_K_M lab/smollm2:tiny
  docker model rm ai/smollm2:360M-Q4_K_M
  docker model ls
```

## Privacy and security

Two facts from the docs to know before you run Model Runner anywhere shared:

- **The API has no authentication.** "Any client that can reach it, including other containers on the same Docker network, can pull, load, and run models, and send inference requests." On an Engine it listens on `127.0.0.1` and the default bridge's gateway; `--host 0.0.0.0` would open it to the network.
- **Usage data.** On Desktop, the **Send usage statistics** setting decides whether model names, the user agent and whether a request came from the host or a container are collected. On Docker Engine, the docs say HEAD requests to Docker Hub record model names "regardless of any settings"; `install-runner --do-not-track` is the runner's option not to track model usage. The docs add that prompts, responses and personal data are never collected.

```mistakes Common mistakes
- **Expecting the Engine's registry mirror to apply.** The runner pulls models itself; `registry-mirrors` in `daemon.json` only serves the image pulls of the Engine.
- **Piping a list of prompts to `docker model run`.** They arrive as one message. Loop over them instead, one `run` each.
- **Trusting a tiny model's answer.** A 360M model names Ottawa as France's capital. Pick a model by the job, and test it.
- **Removing a model to free memory.** `rm` frees disk; a loaded model keeps its memory until `docker model unload` or its timeout.
- **Filtering tags without `docker.io/`.** The store keeps full references: `docker.io/ai/smollm2:360M-Q4_K_M`.
- **Opening the API to the network.** It has no authentication; keep it on loopback and the bridge, or put a proxy with authentication in front.
```
