---
id: inference-engines-and-config
title: Inference engines and configuration
summary: "Model Runner can run a model with llama.cpp, vLLM or Diffusers, and passes each model a configuration: a context size, flags for the engine, how long to stay loaded. Compare the engines and their formats, read what quantization trades, set a model's context and sampling and watch the runner reload it with new arguments, see what the runner refuses, keep a model loaded or let it go, measure throughput with bench, and manage the runner itself: its lifecycle, contexts for a runner elsewhere, and the gateway this build lacks."
minutes: 31
objectives:
  - Choose between llama.cpp, vLLM and Diffusers by hardware, model format and workload
  - Read quantization levels and pick a variant by memory and quality
  - Set a model's context size, engine flags, mode and keep-alive with docker model configure, and read what the engine was started with
  - Benchmark a model at several concurrency levels
  - Stop, restart, reinstall and remove the runner, and reach a runner elsewhere with a Model Runner context
sources:
  - title: Inference engines
    url: https://docs.docker.com/ai/model-runner/inference-engines/
  - title: Configuration options
    url: https://docs.docker.com/ai/model-runner/configuration/
  - title: docker model configure
    url: https://docs.docker.com/reference/cli/docker/model/
  - title: docker model bench
    url: https://docs.docker.com/reference/cli/docker/model/bench/
resources:
  - title: "llama.cpp server options"
    url: https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md
    kind: reference
    note: "Every flag llama-server takes, including the sampling and performance ones the docs list."
  - title: "vLLM engine arguments"
    url: https://docs.vllm.ai/en/latest/configuration/engine_args.html
    kind: reference
    note: "What --hf_overrides and gpu_memory_utilization change in vLLM."
  - title: "GGUF"
    url: https://huggingface.co/docs/hub/gguf
    kind: docs
    note: "The file format llama.cpp loads, and its quantization types."
  - title: "Hugging Face Diffusers"
    url: https://huggingface.co/docs/diffusers/index
    kind: docs
    note: "The library behind Model Runner's image generation."
---

## Three engines

An inference engine loads a model's weights and computes its output. Model Runner ships three, and picks one per model from the model's format. The docs compare them:

| | llama.cpp | vLLM | Diffusers |
| --- | --- | --- | --- |
| Model formats | GGUF | Safetensors, Hugging Face | DDUF |
| Platforms | All (macOS, Windows, Linux) | Linux x86_64 only | Linux (x86_64, ARM64) |
| GPU support | NVIDIA, AMD, Apple Silicon, Vulkan | NVIDIA CUDA only | NVIDIA CUDA only |
| CPU inference | Yes | No | No |
| Quantization | Built-in (Q4, Q5, Q8, …) | Limited | Limited |
| Throughput | Good | High (with batching) | Good |
| Best for | Local development, resource-constrained environments | Production, high throughput | Image generation |

(From the docs; the memory-efficiency row is cut.) The formats decide which engine a model can use:

- **GGUF** is llama.cpp's single-file format: weights, tokenizer, chat template and metadata together, usually quantized. It is what the `ai/…` repositories without a suffix hold.
- **Safetensors** is Hugging Face's format for unquantized weights, a directory of `.safetensors` files and JSON configuration. vLLM loads it; Docker Hub's copies carry a `-vllm` suffix, such as `ai/smollm2-vllm`.
- **DDUF** (Diffusers Unified Format) is one archive holding an image model's parts, for Diffusers.

This node has llama.cpp only, on its two CPUs, which is also the only engine that runs without a GPU. `docker model status` in the first lesson listed the rest as `Not Installed`: `vllm` with `binary not found`, `diffusers`, and two engines the docs do not describe, `mlx` (Apple Silicon only) and `sglang`. vLLM and Diffusers appear here as the docs show them.

```quiz
id: engines-table-incomplete
question: "`docker model status` on this node lists `mlx` and `sglang` among the engines, neither of which appears in the docs' comparison of llama.cpp, vLLM and Diffusers. What should you conclude?"
options:
  - text: "The plugin knows more engines than that table describes, so the table is a comparison of the three main ones rather than the full list"
    correct: true
  - text: "The node is running a patched plugin build"
    why: "This is the released v1.2.6; the extra backends ship with it."
  - text: "`mlx` and `sglang` are aliases for llama.cpp on different platforms"
    why: "They are separate engines. MLX is Apple Silicon only, and SGLang is its own serving runtime."
  - text: "They are engines Docker has removed, still listed for compatibility"
    why: "Nothing says they are removed; they are simply not described in that comparison."
explain: "Read `docker model status` for what a given build actually has, and the table for how the three documented engines differ. On this node every engine but llama.cpp reports `Not Installed`, vLLM with the reason `binary not found`."
```

## llama.cpp and quantization

llama.cpp is the default and needs no setup. Its GPU support per platform, from the docs: Metal on Apple Silicon, CUDA on Windows x64 (drivers 576.57 or later), OpenCL on Windows ARM64 with Adreno 6xx or later, NVIDIA, AMD or Vulkan on Linux x64, and the CPU on any x64 or ARM64 Linux.

**Quantization** stores each weight in fewer bits than the 16 it was trained with. The docs' table:

| Quantization | Bits per weight | Memory usage | Quality |
| --- | --- | --- | --- |
| Q2_K | ~2.5 | Lowest | Reduced |
| Q3_K_M | ~3.5 | Minimal | Acceptable |
| Q4_K_M | ~4.5 | Low | Good |
| Q5_K_M | ~5.5 | Moderate | Excellent |
| Q6_K | ~6.5 | Higher | Excellent |
| Q8_0 | 8 | High | Near-original |
| F16 | 16 | Highest | Original |

"**Recommended**: Q4_K_M offers the best balance of quality and memory usage for most use cases" (from the docs). The arithmetic: the weights take about parameters × bits ÷ 8 bytes. SmolLM2's 362 million parameters at about 4.5 bits come to about 200 MB, and its file is 270 MB because some tensors stay at higher precision (hence `IQ2_XXS/Q4_K_M`, a mix). An 8-billion-parameter model is about 4.5 GB at Q4_K_M and 16 GB at F16, which decides whether it fits a machine at all. Docker Hub puts the quantization in the tag, as in `ai/llama3.2:3B-Q4_K_M`.

The docs show `docker model run ai/smollm2 --backend llama.cpp` to name the engine. The plugin here, v1.2.6, has no such flag:

```console runnable
$ docker model run ai/smollm2:360M-Q4_K_M --backend llama.cpp
unknown flag: --backend

Usage:  docker model run MODEL [PROMPT]

Run 'docker model run --help' for more information
```

The engine follows from the model's format; in the API, the engine can be named in the path, `/engines/llama.cpp/v1/…`.

```quiz
id: quant-mixed
question: "SmolLM2 has 362 million parameters, and Q4_K_M is about 4.5 bits per weight, which predicts roughly 200 MB. The file is larger than that, and `docker model ls` reports its quantization as `IQ2_XXS/Q4_K_M`. Why?"
options:
  - text: "A quantization is a mix: some tensors are kept at higher precision, so the real file exceeds the single-rate estimate"
    correct: true
  - text: "The file also holds the tokenizer, chat template and metadata, which is the whole difference"
    why: "GGUF does hold those, but they are small; the precision mix is what moves the number."
  - text: "The estimate should use 8 bits, because files are byte-aligned"
    why: "Q4_K_M really is about 4.5 bits per weight on average; alignment does not double the size."
  - text: "`ls` reports the sparse maximum rather than the bytes used"
    why: "That is how Docker Desktop's Docker.raw disk image behaves, not a model file."
explain: "Treat parameters × bits ÷ 8 as a floor for planning memory, not an exact size. It is still the arithmetic that decides whether a model fits: an 8-billion-parameter model is about 4.5 GB at Q4_K_M and about 16 GB at F16."
```

## vLLM

vLLM batches many requests together on a GPU, which gives it more throughput under load. From the docs: Linux x86_64 with NVIDIA CUDA, or Windows with WSL 2 on Docker Desktop 4.54 or later; not macOS, Linux ARM64 or AMD GPUs; never on the CPU alone. On an Engine it is a runner installed with that backend:

```console runnable
$ docker model install-runner --backend vllm --gpu cuda
$ docker model status
Docker Model Runner is running

Status:
llama.cpp: running llama.cpp version: c22473b
vllm: running vllm version: 0.11.0
```

(Output from the docs; a newer plugin prints the table the first lesson showed.) Then `docker model run ai/smollm2-vllm` runs the Safetensors variant, and its API path is `/engines/vllm/v1/chat/completions`. vLLM is configured through `--hf_overrides`, a JSON object of Hugging Face model settings, and `--gpu-memory-utilization`:

```console runnable
$ docker model configure --hf_overrides '{"max_model_len": 8192}' ai/model-vllm
```

The docs' common settings: `max_model_len` (the maximum context), `gpu_memory_utilization` (the fraction of GPU memory to take, 0.9 in their example; lower it on out-of-memory errors), and `tensor_parallel_size` (how many GPUs to split the model across). They choose between the two engines like this:

| Scenario | Engine (from the docs) |
| --- | --- |
| Single user, local development | llama.cpp |
| Multiple concurrent requests | vLLM |
| Limited GPU memory | llama.cpp (with quantization) |
| Maximum throughput | vLLM |
| CPU-only system | llama.cpp |
| Apple Silicon Mac | llama.cpp |
| Production deployment | vLLM (if hardware supports it) |

When vLLM will not start, their checklist is `nvidia-smi` on the host, then `docker run --rm --gpus all nvidia/cuda:12.0-base nvidia-smi` to see the GPU from a container, then the platform.

```quiz
id: vllm-oom
question: "vLLM starts, then fails with an out-of-memory error from CUDA. Which setting do the docs reach for, and in which direction?"
options:
  - text: "Lower `gpu_memory_utilization`, the fraction of GPU memory vLLM claims, which their example sets to 0.9"
    correct: true
  - text: "Raise `gpu_memory_utilization`, so vLLM reserves its memory before anything else can"
    why: "It is a fraction of the card; raising it asks for more of a card that is already full."
  - text: "Raise `max_model_len`, so the batch is spread over more tokens"
    why: "`max_model_len` is the maximum context. Raising it needs more memory, not less."
  - text: "Set `tensor_parallel_size` to 1, since parallelism is what exhausted the card"
    why: "`tensor_parallel_size` splits a model across several GPUs, which relieves one card rather than exhausting it."
explain: "These go through `docker model configure --hf_overrides '{\"max_model_len\": 8192}'` as a JSON object of Hugging Face settings, with `--gpu-memory-utilization` as its own flag. When vLLM will not start at all, the docs' checklist is `nvidia-smi` on the host, then the same inside a container, then the platform."
```

## Diffusers

Diffusers generates images. It needs an NVIDIA GPU with CUDA on Linux, x86_64 or ARM64. From the docs:

```console runnable
$ docker model reinstall-runner --backend diffusers --gpu cuda
$ docker model pull stable-diffusion:Q4
$ curl -s -X POST http://localhost:12434/engines/diffusers/v1/images/generations \
  -H "Content-Type: application/json" \
  -d '{
    "model": "stable-diffusion:Q4",
    "prompt": "A picture of a nice cat",
    "size": "512x512"
  }' | jq -r '.data[0].b64_json' | base64 -d > image.png
```

The request takes `model`, `prompt` and `size` (`WIDTHxHEIGHT`). The answer is JSON with the PNG in base64 in `data[0].b64_json`; `jq -r` extracts it and `base64 -d` decodes it to a file.

All three engines can run at once, and `/engines/v1/…` without an engine name picks one per model. `install-runner --backend` adds an engine, `reinstall-runner --backend` replaces the runner with one, and `uninstall-runner --backend vllm` removes an engine installed later (the reference calls these "deferred" backends). The docs list `--gpu` values `cuda`, `rocm`, `vulkan` and `metal`; this plugin's help lists `none`, `auto`, `cuda`, `rocm`, `musa` and `cann`.

## Context size

The **context** is the number of tokens the model can hold at once: the system prompt, the whole conversation so far and the answer being written. Past it, a request fails or the oldest text is dropped. From the docs:

> Larger context sizes require more memory (RAM/VRAM). If you experience out-of-memory errors, reduce the context size. As a rough guide, each additional 1,000 tokens requires approximately 100-500 MB of additional memory, depending on the model size. (from the docs)

Their guidelines: 2,048 for simple queries (low memory), 4,096 for standard conversations, 8,192 for long conversations, and 16,384 or more for documents spanning many files (high memory).

A model has a **maximum** it was trained for, in its GGUF metadata, and a **configured** size, the one the engine is started with, which must not exceed it. `inspect` shows the first; for the packaged model in the next lesson it prints `"llama.context_length": "8192"`. The docs say llama.cpp defaults to 4,096 tokens, vLLM to the model's maximum, and that "the actual default varies by model". Here, with nothing configured, the engine was started with no `--ctx-size` at all, and llama.cpp took the model's own 8,192:

```console runnable
$ docker model logs | grep -E 'backend args|n_ctx_slot' | tail -2
time=2026-09-29T00:45:56.726Z level=INFO msg="backend args" backend=llama.cpp args="[-ngl 999 --metrics --threads 2 --model /models/bundles/sha256/354bf30d…/model/model.gguf --host inference-runner-0.sock --jinja]"
time=2026-09-29T00:45:58.384Z level=INFO msg="0.01.641.968 I srv    load_model: initializing, n_slots = 4, n_ctx_slot = 8192, kv_unified = 'true'"
```

Read the logs rather than assume a default.

## docker model configure

`docker model configure` (alias `config`) stores settings for one model, which the runner applies every time it loads it:

```console runnable
$ docker model configure --context-size 2048 --keep-alive 10m ai/smollm2:360M-Q4_K_M -- --temp 0 --top-k 1
$ docker model ps
MODEL NAME           BACKEND    MODE        UNTIL
smollm2:360m-q4_k_m  llama.cpp  completion  Loading...
```

- **`--context-size 2048`**: the engine's context, passed to llama.cpp as `--ctx-size`.
- **`--keep-alive 10m`**: how long the model stays loaded after its last request (below).
- **Everything after `--`**: runtime flags, passed to the engine as they are. `--temp 0 --top-k 1` makes llama.cpp always pick the likeliest token, the docs' "deterministic output" example; a request's own `temperature` still overrides it.

The model was loaded when this ran, so the runner evicted it and loaded it again with the new arguments, hence `Loading...`. The log shows the engine's new command line:

```console runnable
$ docker model logs 2>&1 | grep 'backend args' | tail -1 | grep -o -- '--ctx-size.*--jinja'
--ctx-size 2048 --temp 0 --top-k 1 --jinja
$ docker model logs 2>&1 | grep n_ctx_slot | tail -1
time=2026-09-29T00:51:33.737Z level=INFO msg="0.00.403.203 I srv    load_model: initializing, n_slots = 4, n_ctx_slot = 2048, kv_unified = 'true'"
```

`configure show` prints what is stored, for one model or all:

```console runnable
$ docker model configure show ai/smollm2:360M-Q4_K_M
[
  {
    "Backend": "llama.cpp",
    "Model": "docker.io/ai/smollm2:360M-Q4_K_M",
    "ModelID": "sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9",
    "Mode": "completion",
    "Config": {
      "context-size": 2048,
      "runtime-flags": [
        "--temp",
        "0",
        "--top-k",
        "1"
      ],
      "keep_alive": "10m0s"
    }
  }
]
```

Each entry is one model in one **mode**. `--mode` picks it: `completion` (the default, for text), `embedding`, `reranking` (scoring how well documents match a query) or `image-generation`. A model used for two jobs has an entry for each:

```console runnable
$ docker model configure --mode embedding ai/smollm2:360M-Q4_K_M
$ docker model configure show | jq -c '.[] | {Mode, Config}'
{"Mode":"completion","Config":{"context-size":-1}}
{"Mode":"embedding","Config":{}}
```

Four behaviours to know, all seen here:

1. **A configure replaces the whole entry.** Setting only `--keep-alive 5m` afterwards left `{"keep_alive":"5m0s"}`, and the context size and flags were gone. Always pass every setting you want.
2. **`-1` resets.** `--context-size -1` returns to the default, as the docs say, and is stored as `-1`.
3. **The runner refuses flags it manages itself**, with an HTTP 500 from its API:

   ```console runnable
   $ docker model configure ai/smollm2:360M-Q4_K_M -- --host 0.0.0.0
   runtime flag "--host" is not allowed for backend "llama.cpp"
    (500 Internal Server Error)
   $ docker model configure ai/smollm2:360M-Q4_K_M -- --model /etc/passwd
   runtime flag "--model" is not allowed for backend "llama.cpp"
    (500 Internal Server Error)
   ```

   `--host` would open the engine's socket to the network and `--model` would load another file, past the runner's API and its store.
4. **Configurations live in the runner, not on disk.** The docs say a configuration "persists until the model is removed", but restarting the runner emptied it here:

   ```console runnable
   $ docker model configure --context-size 2048 ai/smollm2:360M-Q4_K_M; docker model restart-runner
   Removing container docker-model-runner (32af9b36277e)...
   Warning: render group not found, skipping group addition
   Starting model runner container docker-model-runner...
   $ docker model configure show
   []
   ```

   Compose sets them again on every `up` (a later lesson).

Nor does `configure` check a size against the model or your memory: `--context-size 999999999` returned exit status 0 without a word.

The remaining options: `--think` turns on reasoning for models that think before answering (such as Qwen3); `--speculative-draft-model`, `--speculative-num-tokens` and `--speculative-min-acceptance-rate` set up **speculative decoding**, where a small draft model guesses several tokens ahead and the large model checks them in one pass, which is faster when the guesses are often right; and `--gpu-memory-utilization` and `--hf_overrides` are for vLLM.

```quiz
id: configure-replaces
question: "You ran `docker model configure --context-size 8192 ai/qwen2.5-coder -- --temp 0.2`, and later `docker model configure --keep-alive 1h ai/qwen2.5-coder`. What does the model load with now?"
options:
  - text: "A one-hour keep-alive, the default context and no runtime flags"
    correct: true
  - text: "Context 8192, --temp 0.2 and a one-hour keep-alive"
    why: "Each configure replaces the model's entry for that mode; it does not merge."
  - text: "Context 8192 and --temp 0.2; keep-alive cannot be set alone"
    why: "It can, and doing so dropped the rest."
  - text: "Nothing changes until the runner restarts"
    why: "A loaded model is reloaded at once with the new entry."
explain: "Pass every setting in each configure, and check with `docker model configure show`."
```

## The engine's flags

The docs list the llama.cpp flags you are most likely to pass after `--`:

| Flag | Meaning (from the docs) | Default |
| --- | --- | --- |
| `--temp` | Lower is more deterministic, higher more creative, 0.0–2.0 | 0.8 |
| `--top-k` | Sample only from the K likeliest tokens, 1–100 | 40 |
| `--top-p` | Nucleus sampling threshold, 0.0–1.0 | 0.9 |
| `--min-p` | Minimum probability threshold | 0.05 |
| `--repeat-penalty` | Penalty for repeating tokens, 1.0–2.0 | 1.1 |
| `--threads`, `--threads-batch` | CPU threads for generation and for prompt processing | Auto |
| `--batch-size` | Batch size for prompt processing; higher is faster | 512 |
| `--mlock` | Lock the model in memory so it is never swapped | Off |
| `--no-mmap` | Read the file into memory instead of mapping it | Off |
| `--n-gpu-layers` | Layers to put on the GPU; lower it when VRAM runs out | All |
| `--main-gpu`, `--split-mode` | Which GPU, and `none`, `layer` or `row` across several | 0, `layer` |
| `--rope-scaling`, `--rope-freq-base`, `--rope-freq-scale` | Stretch the positional encoding for longer contexts | Model's |
| `--no-prefill-assistant` | Disable assistant pre-fill | Off |
| `--reasoning-budget` | Token budget for reasoning models | 0 |

Some are set by the runner already: `--threads 2` (the node's CPUs), `-ngl 999` (all layers to the GPU), `--metrics` and `--jinja` appear in every command line above. The docs' presets for Compose combine them: `--temp 0.1 --top-k 1 --batch-size 1024` with a 4,096 context for code completion, `--temp 0.7 --top-p 0.9 --repeat-penalty 1.1` with 8,192 for a chat assistant, and `--threads 4` with 2,048 on a machine short of memory.

```quiz
id: runner-set-flags
question: "Every `backend args` line in this lesson's logs contains `-ngl 999`, `--threads 2`, `--metrics` and `--jinja`, whether or not anything was configured. Where do they come from?"
options:
  - text: "The runner adds them itself when it starts the engine; `--threads 2` matches this node's two CPUs"
    correct: true
  - text: "They are llama.cpp's compiled-in defaults, printed for completeness"
    why: "The log shows the command line the runner built. Defaults are what llama.cpp uses when a flag is absent."
  - text: "They were left behind by an earlier `docker model configure`"
    why: "`configure show` would list them, and they appear before anything is configured."
  - text: "They come from the model's GGUF metadata, which can request engine flags"
    why: "Metadata supplies values such as the context length, not the engine's command line."
explain: "So your flags after `--` are added to a command line that already has some. `-ngl 999` offers all layers to a GPU, harmlessly on a CPU-only node, and `--jinja` enables the chat template from the model's metadata."
```

## Keep-alive

A model stays loaded after its last request for its **keep-alive**, five minutes by default. `--keep-alive` takes a duration (`5m`, `1h`), `0` to unload as soon as a request ends, or `-1` to never unload. With 20 seconds:

```console runnable
$ docker model configure --keep-alive 20s ai/smollm2:360M-Q4_K_M
$ docker model run ai/smollm2:360M-Q4_K_M 'Say ok.' </dev/null >/dev/null; docker model ps; date -u +%T
MODEL NAME           BACKEND    MODE        UNTIL
smollm2:360m-q4_k_m  llama.cpp  completion  19 seconds from now
01:55:33
$ sleep 35; date -u +%T; docker model ps
01:56:08
MODEL NAME  BACKEND  MODE  UNTIL
$ docker model logs 2>&1 | grep -E 'Evict' | tail -2
time=2026-09-29T01:55:53.280Z level=INFO msg="Evicting backend runner" backend=llama.cpp model=sha256:354bf30d…  modelRef=ai/smollm2:360M-Q4_K_M mode=completion
time=2026-09-29T01:55:53.333Z level=INFO msg="Evicted runner(s)" count=1
```

Loaded at 01:55:33, evicted at 01:55:53, twenty seconds later. The trade-off: a long keep-alive holds memory that other models may need; a short one makes the next request wait for a load (about 1.5 s here, far longer for a large model on a GPU).

## bench

`docker model bench` measures tokens per second with 1, 2, 4 and 8 requests at once by default (`--concurrency`), each level for `--duration` (30 s), sending `--prompt` (a 100-word summary on whales) with a `--timeout` of 5 minutes per request; `--json` for scripts. Two levels, 10 seconds each:

```console runnable
$ docker model bench --concurrency 1,2 --duration 10s ai/smollm2:360M-Q4_K_M
Prompt: Write a comprehensive 100 word summary on whales and their impact on society.
Duration: 10s per concurrency level
Concurrency levels: [1 2]

Running benchmark with concurrency: 1
  Tokens per second: 41.59 TPS
  Requests per second: 0.16 RPS
  Total tokens: 1063
  Total requests: 4
  Total time: 25.561444053s

Running benchmark with concurrency: 2
request failed during benchmark: error executing request: Post "http://localhost:12434/engines/v1/chat/completions": context canceled
  Tokens per second: 41.19 TPS
  Requests per second: 0.17 RPS
  Total tokens: 1414
  Total requests: 6
  Total time: 34.330283641s


Benchmark #1: Tokens per Second at Different Concurrency Levels

Concurrency 1: 41.59 tokens/sec (rel. speed: 1.00x) fastest
Concurrency 2: 41.19 tokens/sec (rel. speed: 0.99x)

Summary:
--------------------------------------------------
Metric                    Value
--------------------------------------------------
Max Tokens/sec            41.59
Best concurrency          1
--------------------------------------------------

Detailed Results:
--------------------------------------------------------------------------------
Concurrency  Tokens/sec      Rel. Speed      Requests/sec    Total Tokens
--------------------------------------------------------------------------------
1            41.59           1.00            0.16            1063
2            41.19           0.99            0.17            1414
--------------------------------------------------------------------------------
```

**Rel. Speed** divides each level's tokens per second by the fastest level's. The duration is when bench stops starting new requests: it waits for those in flight, so a level took 25 s and 34 s, not 10, and one request was cancelled when it ran out. Two requests at once gave no more tokens per second than one: on two CPU threads, llama.cpp was already using the whole machine for one request. On a GPU, where one request leaves the hardware idle between steps, concurrency raises the total, and that is the number vLLM is built to push.

## Managing the runner

On Docker Engine the runner is a container that the plugin manages; these commands say "(Docker Engine only)" in their help, because Desktop runs the runner itself.

| Command | What it does |
| --- | --- |
| `install-runner` | Pulls `docker/model-runner` and creates the container; when one is running, says so and changes nothing. Any command that needs the runner runs it first |
| `start-runner` | Creates the container "without pulling container images" (from the reference), from the image already there |
| `stop-runner` | Removes the container and keeps the image; `--models` also removes the models volume |
| `restart-runner` | Removes the container and creates it again without pulling |
| `reinstall-runner` | Removes the container and creates it "with the specified configuration", such as a new `--backend` or `--gpu`; "Models and images are preserved" (from the reference) |
| `uninstall-runner` | Removes the container; `--images` also removes the runner images, `--models` the models volume, `--backend vllm` only that engine |

All but `stop-runner` and `uninstall-runner` take the options the first lesson listed (`restart-runner` a shorter set: `--gpu`, `--host`, `--port`, `--proxy-cert`, `--debug`, `--do-not-track`). They are not remembered: each command creates the container from its own flags and the defaults. A runner moved to another port, then restarted:

```console runnable
$ docker model reinstall-runner --port 12500
Removing container docker-model-runner (8dd15d19ddb3)...
latest: Pulling from docker/model-runner
…
Starting model runner container docker-model-runner...
standalone model runner took too long to initialize
$ docker inspect docker-model-runner --format '{{json .HostConfig.PortBindings}}'
{"12500/tcp":[{"HostIp":"127.0.0.1","HostPort":"12500"},{"HostIp":"172.17.0.1","HostPort":"12500"}]}
$ docker model status
Failed to get Docker Model Runner status: error querying /models: Get "http://localhost:12434/models": dial tcp [::1]:12434: connect: connection refused
$ docker model restart-runner
Removing container docker-model-runner (fe8f712844c9)...
Warning: render group not found, skipping group addition
Starting model runner container docker-model-runner...
$ docker inspect docker-model-runner --format '{{json .HostConfig.PortBindings}}'
{"12434/tcp":[{"HostIp":"127.0.0.1","HostPort":"12434"},{"HostIp":"172.17.0.1","HostPort":"12434"}]}
```

(Three pull lines cut.) Two lessons in one: the runner on 12500 was fine, but the CLI kept asking `localhost:12434`, so the reinstall reported a timeout and `status` failed; and `restart-runner` without `--port` put it back on 12434. A runner on another port needs a context pointing at it (below). The help's other default ports, 12435 and 12445, are for what it calls "Cloud mode".

Stopping keeps both the image and the models:

```console runnable
$ docker model stop-runner
Removing container docker-model-runner (028a7aa0125f)...
$ docker ps -a --format '{{.Names}} {{.Status}}'; docker volume ls -q
registry Up About a minute
9e54c0a48ce1db74973876af7e5b35559550a33ec52f85ff64894445400a03ae
docker-model-runner-models
```

(The `registry` container and its anonymous volume belong to the next lesson.) There is no stopped container: `stop-runner` removed it, and `start-runner` creates a new one. Any command that needs the runner, such as `docker model ls`, installs it again first:

```console runnable
$ docker model ls
latest: Pulling from docker/model-runner
Digest: sha256:5bdc2bac71c1b70453f7dec5b527031bc6d8d99b8d1b2a10a8bcca073ae257a3
Status: Image is up to date for docker/model-runner:latest
Successfully pulled docker/model-runner:latest
Warning: render group not found, skipping group addition
Starting model runner container docker-model-runner...
MODEL NAME           PARAMETERS  QUANTIZATION    ARCHITECTURE  MODEL ID      CREATED        CONTEXT  SIZE
smollm2:360M-Q4_K_M  361.82 M    IQ2_XXS/Q4_K_M  llama         354bf30d0aa3  18 months ago           256.35 MiB
…
$ docker model start-runner
Model Runner container docker-model-runner (c0880894a7c2) is already running
```

(Other models cut.) `uninstall-runner` without flags behaves like `stop-runner`, and left the 4.02 GB `docker/model-runner:latest` image and the models volume in place; a later `install-runner` found the model where it was (`docker model ls -q` printed `354bf30d0aa3`). To take Model Runner off an Engine completely: `docker model uninstall-runner --images --models`.

The TLS options on `install-runner`, `start-runner` and `reinstall-runner` serve the API over HTTPS as well, on `--tls-port` (12444 by default), with `--tls-cert` and `--tls-key` or, as the help says, certificates it generates itself.

## Contexts

A **Model Runner context** points the CLI at a runner somewhere else, much as a Docker context points `docker` at another Engine. They are separate from Docker contexts and stored in `~/.docker/model/contexts.json`:

```console runnable
$ docker model context create lab --host http://172.17.0.1:12434 --description 'the node over the bridge'
Context "lab" created.
$ docker model context ls
NAME     HOST                     DESCRIPTION                   CURRENT
default  (auto-detect)            Auto-detected Docker context  *
lab      http://172.17.0.1:12434  the node over the bridge
$ docker model context use lab && docker model ls && docker model context inspect lab
Current context is now "lab".
MODEL NAME           PARAMETERS  QUANTIZATION    ARCHITECTURE  MODEL ID      CREATED        CONTEXT  SIZE
smollm2:360M-Q4_K_M  361.82 M    IQ2_XXS/Q4_K_M  llama         354bf30d0aa3  18 months ago           256.35 MiB
[
    {
        "name": "lab",
        "host": "http://172.17.0.1:12434",
        "tls": {
            "enabled": false
        },
        "description": "the node over the bridge",
        "createdAt": "2026-09-29T01:58:39.31685884Z"
    }
]
$ docker model context use default; docker model context rm lab
Current context is now "default".
Context "lab" removed.
```

- **`default (auto-detect)`**: find the runner through the current Docker context, as every command so far did.
- **`--host`**: the runner's API base URL. `172.17.0.1:12434` is this node's own runner by its bridge address; on a team, it would be a GPU machine's runner started with `--host 0.0.0.0`.
- **`--tls`**, **`--tls-ca-cert`** and **`--tls-skip-verify`** connect to a runner started with `--tls`.

With the runner on port 12500 from above, `status` failed on the default context and worked through one made for it:

```console runnable
$ docker model context create p12500 --host http://127.0.0.1:12500 && docker model context use p12500 && docker model status | head -1 && docker model ls -q
Context "p12500" created.
Current context is now "p12500".
Docker Model Runner is running
354bf30d0aa3
```

The API has no authentication, so a runner reachable over a network answers anyone who can reach it: put it behind TLS and a firewall, or behind a gateway with a key.

## The gateway

The reference documents `docker model gateway`: an OpenAI-compatible proxy on port 4000 that routes model names to providers, Model Runner among them, with retries and fallbacks. Its configuration, from the docs:

```yaml
model_list:
  - model_name: smollm2
    params:
      model: docker_model_runner/ai/smollm2
      api_base: http://localhost:12434/engines/llama.cpp/v1

general_settings:
  master_key: os.environ/GATEWAY_API_KEY
```

- **`model_list`**: the names clients ask for (`model_name`), each mapped to `provider/model` (`docker_model_runner`, `openai`, `anthropic`, `ollama`, `groq`, `vllm` and more) and, optionally, an `api_base` and an `api_key`.
- **`master_key`**: when set, clients must send it as a Bearer token or in `x-api-key`. `os.environ/NAME` reads it from the environment.
- **`num_retries`** and **`fallbacks`** (such as `- smart: [fast, local]`) retry a failed request and then try other names.

The released plugin does not include it:

```console runnable
$ GATEWAY_API_KEY=labkey docker model gateway --config config.yaml --port 4000
gateway is not available in this build; rebuild with 'make build-cli'
```

So the gateway exists in the source and the reference, but not in v1.2.6's binary. For a key in front of Model Runner today, put another proxy in front of it, or build the plugin as the message says.

```quiz
id: gateway-missing
question: "You need an API key in front of Model Runner today, and `docker model gateway` answers `gateway is not available in this build`. What is the situation?"
options:
  - text: "The gateway is in the source and the reference but not in this binary, so a key means another proxy in front of the runner, or building the plugin yourself"
    correct: true
  - text: "The gateway needs a Business subscription, which the message is reporting obliquely"
    why: "It names a build, not a licence: `rebuild with 'make build-cli'`."
  - text: "Set `master_key` in the configuration and the command becomes available"
    why: "The command never runs, so its configuration is never read."
  - text: "Use `--tls` on the runner instead, which adds the key"
    why: "TLS encrypts and authenticates the server, not the client. It adds no API key."
explain: "This matters because the runner's own API has no authentication at all: one reachable over a network answers anyone who can reach it. Put it behind TLS and a firewall, or behind a proxy that checks a key."
```

```task
id: deterministic-coder
title: A deterministic model with a short context
goal: |
  An app that turns text into commands needs `ai/smollm2:360M-Q4_K_M` to answer the same way every time, and to use little memory. Configure the model so that, whenever it loads, llama.cpp gets a context of 2048 tokens and the runtime flags `--temp 0 --top-k 1`, in that order, and it stays loaded 10 minutes after its last request.

  Then make sure the model is loaded with exactly those settings.
hints:
  - "`docker model configure --context-size … --keep-alive … MODEL -- FLAGS…`"
  - "One configure must carry all three settings: each replaces the model's entry."
  - "`docker model logs | grep 'backend args' | tail -1` shows the command line the engine last started with."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  docker model unload --all >/dev/null 2>&1
  docker model configure --context-size -1 ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  docker model run -d ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
checks:
  - name: The stored configuration has context 2048 and the two flags
    run: docker model configure show ai/smollm2:360M-Q4_K_M | jq -r '.[] | select(.Mode == "completion") | "\(.Config["context-size"]) \(.Config["runtime-flags"] | join(" "))"'
    expect: 2048 --temp 0 --top-k 1
  - name: It stays loaded 10 minutes
    run: docker model configure show ai/smollm2:360M-Q4_K_M | jq -r '.[] | select(.Mode == "completion") | .Config.keep_alive'
    match: '10m(0s)?'
  - name: The engine was last started with those arguments
    run: docker model logs 2>&1 | grep 'backend args' | tail -1 | grep -o -- '--ctx-size 2048 --temp 0 --top-k 1'
    expect: --ctx-size 2048 --temp 0 --top-k 1
  - name: The model is loaded
    run: docker model ps | awk 'NR > 1 {print $1}'
    expect: smollm2:360m-q4_k_m
solution: |
  docker model configure --context-size 2048 --keep-alive 10m ai/smollm2:360M-Q4_K_M -- --temp 0 --top-k 1
  docker model run -d ai/smollm2:360M-Q4_K_M
  docker model configure show ai/smollm2:360M-Q4_K_M
```

```mistakes Common mistakes
- **Configuring one setting at a time.** Each `configure` replaces the entry; the last one wins alone.
- **Assuming the default context.** The docs say 4,096 for llama.cpp; here the engine took the model's 8,192. Read `n_ctx_slot` in the logs.
- **A context larger than memory allows.** Every 1,000 tokens can cost hundreds of megabytes; lower the context before blaming the model.
- **Passing `--host` or `--model` as runtime flags.** The runner refuses both; the API is the only way in.
- **Counting on a configuration surviving the runner.** `restart-runner` empties it; set it again, or let Compose set it.
- **Expecting vLLM or Diffusers on a laptop CPU.** Both need an NVIDIA GPU with CUDA; llama.cpp is the only CPU engine.
- **Reading more concurrency as more speed.** On a CPU, one request can already use every thread; `bench` tells you.
- **Moving the runner's port and nothing else.** The CLI still asks 12434; add a context with the new `--host`. And pass the port again on every restart.
- **Leaving the runner image behind.** `stop-runner` and a bare `uninstall-runner` keep the 4 GB image; `uninstall-runner --images --models` removes everything.
```
