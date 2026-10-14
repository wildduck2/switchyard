---
id: model-runner-api
title: Calling models through the API
summary: "Model Runner answers in the OpenAI, Anthropic and Ollama dialects on one port. Call each with curl and read every field of the answers, stream tokens, constrain output to a JSON schema, let a model call a tool, make embeddings with a model built for them, reach the API from containers on the default bridge and on your own networks, and point SDKs and coding tools at it."
minutes: 28
objectives:
  - Choose the base URL for host processes, containers and Compose services on Docker Desktop and Docker Engine
  - Call chat and text completions through the OpenAI-compatible API, and read the response, usage and timings
  - Stream responses, constrain output with a JSON schema, and read a tool call
  - Make embeddings with an embedding model, and use the Anthropic, Ollama and native endpoints
  - Configure SDKs, coding assistants and Open WebUI to use Model Runner
sources:
  - title: DMR REST API
    url: https://docs.docker.com/ai/model-runner/api-reference/
  - title: IDE and tool integrations
    url: https://docs.docker.com/ai/model-runner/ide-integrations/
  - title: Open WebUI integration
    url: https://docs.docker.com/ai/model-runner/openwebui-integration/
  - title: DMR examples
    url: https://docs.docker.com/ai/model-runner/examples/
resources:
  - title: "OpenAI API: chat completions"
    url: https://platform.openai.com/docs/api-reference/chat/create
    kind: reference
    note: "The request and response shapes that /engines/v1 follows."
  - title: "Anthropic Messages API"
    url: https://platform.claude.com/docs/en/api/messages
    kind: reference
    note: "The shape of /anthropic/v1/messages."
  - title: "llama.cpp server"
    url: https://github.com/ggml-org/llama.cpp/tree/master/tools/server
    kind: reference
    note: "The engine behind the API: its timings, sampling options and grammar-constrained output."
  - title: "docker/hello-genai"
    url: https://github.com/docker/hello-genai
    kind: tool
    note: "Docker's sample app that calls a local model from Go, Python and Node."
---

## One port, several dialects

On Docker Engine the API listens on port 12434; on Docker Desktop it does too once host-side TCP support is on. It speaks four dialects, from the docs:

| API | Use case (from the docs) | Paths |
| --- | --- | --- |
| OpenAI | Most AI frameworks and tools | `/engines/v1/…`, also `/v1/…` |
| Anthropic | Tools built for Claude | `/anthropic/v1/messages`, also `/v1/messages` |
| Ollama | Tools built for Ollama | `/api/…` |
| DMR native | Model management | `/models/…` |

A fifth, image generation, needs the Diffusers engine and an NVIDIA GPU (next lesson).

The **base URL** is what a client puts before those paths, and it depends on where the client runs. From the docs:

| Where the client runs | Docker Desktop | Docker Engine |
| --- | --- | --- |
| On the host | `http://localhost:12434`, with TCP support on | `http://localhost:12434` |
| In a container | `http://model-runner.docker.internal` | `http://172.17.0.1:12434` |

On Desktop, `model-runner.docker.internal` is a name Desktop resolves inside every container, on port 80. On an Engine it is not; the previous lesson showed why `172.17.0.1` works: the runner publishes port 12434 on the default bridge's gateway. Programs on a Desktop host can also skip TCP and go through Docker's own socket, with the path prefixed by `/exp/vDD4.40` (from the docs):

```console
curl --unix-socket $HOME/.docker/run/docker.sock \
    localhost/exp/vDD4.40/engines/v1/chat/completions …
```

```quiz
id: api-base-url-by-place
question: "An application in a container must reach Model Runner. What base URL, on Docker Desktop and on Docker Engine?"
options:
  - text: "`http://model-runner.docker.internal` on Desktop, which resolves inside every container on port 80; `http://172.17.0.1:12434` on an Engine, the default bridge's gateway where the runner publishes its port"
    correct: true
  - text: "`http://localhost:12434` on both, since the runner is on the host either way"
    why: "`localhost` inside a container is the container. That URL is the one for a client on the host."
  - text: "`http://model-runner.docker.internal:12434` on both, with Desktop and Engine resolving the name differently"
    why: "The name is Desktop's and is served on port 80; an Engine does not resolve it at all."
  - text: "`http://host.docker.internal:12434` on Desktop and the same on an Engine with an extra host entry"
    why: "That name reaches the host. The documented container URL on Desktop is `model-runner.docker.internal`."
explain: "A program on a Desktop host can also skip TCP entirely and go through Docker's own socket, with the path prefixed by `/exp/vDD4.40` - `curl --unix-socket $HOME/.docker/run/docker.sock localhost/exp/vDD4.40/engines/v1/chat/completions`. Four dialects share the port: OpenAI under `/engines/v1/`, Anthropic under `/anthropic/v1/messages`, Ollama under `/api/`, and the native model-management endpoints under `/models/`."
```

## A chat completion

This is the request most apps send: a list of messages, each with a `role` (`system` for instructions, `user` for the person, `assistant` for the model's earlier answers) and `content`:

```console runnable
$ curl -s http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"system","content":"Answer in one short sentence."},{"role":"user","content":"What is Docker?"}],"max_tokens":40,"temperature":0}' | jq .
{
  "choices": [
    {
      "finish_reason": "stop",
      "index": 0,
      "message": {
        "role": "assistant",
        "content": "Docker is a containerization platform that allows developers to package and run applications in isolated, lightweight containers."
      }
    }
  ],
  "created": 1790642869,
  "model": "/models/bundles/sha256/354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9/model/model.gguf",
  "system_fingerprint": "b9879-72874f559",
  "object": "chat.completion",
  "usage": {
    "completion_tokens": 22,
    "prompt_tokens": 24,
    "total_tokens": 46,
    "prompt_tokens_details": {
      "cached_tokens": 3
    }
  },
  "id": "chatcmpl-9W2USsVGgGLrRNIn2SXeU3ns0YVV4oHz",
  "timings": {
    "cache_n": 3,
    "prompt_n": 21,
    "prompt_ms": 340.425,
    "prompt_per_token_ms": 16.210714285714285,
    "prompt_per_second": 61.68759638686935,
    "predicted_n": 22,
    "predicted_ms": 429.664,
    "predicted_per_token_ms": 19.530181818181816,
    "predicted_per_second": 51.20280032769792
  }
}
```

The request:

- **`model`**: the full reference, namespace and all. The docs: "use the full model identifier including the namespace". `ai/smollm2` with no tag means `ai/smollm2:latest`, which is a different model from `:360M-Q4_K_M` unless both are pulled and are the same.
- **`max_tokens`**: stop after 40 tokens at most. A token is a piece of a word; this model's tokenizer made 22 of the answer.
- **`temperature`**: how random each pick of the next token is, 0.0 to 2.0 per the docs. `0` always picks the likeliest, so the same request gives the same answer.

The docs list the other OpenAI parameters Model Runner accepts: `top_p` (sample only from the likeliest tokens that add up to this probability), `stream`, `stop` (strings that end the answer), `presence_penalty` and `frequency_penalty` (discourage repeating, -2.0 to 2.0), and `prompt` for the older completions endpoint.

The response:

- **`choices`**: one answer here. **`finish_reason`** says why it ended: `stop` means the model finished; `length` means `max_tokens` cut it off; `tool_calls` means it wants a tool (below).
- **`model`**: the path of the GGUF file llama.cpp loaded, not the name you sent. Do not compare it with your request's `model`.
- **`system_fingerprint`**: the engine's build, `b9879-72874f559`.
- **`object`**: `chat.completion`, which clients check.
- **`usage`**: tokens in (`prompt_tokens`, 24: the two messages wrapped in the model's chat template), out (`completion_tokens`, 22), and `cached_tokens`, the start of the prompt the engine still had from the previous request and did not compute again.
- **`timings`**: llama.cpp's own numbers, which OpenAI does not have: 21 prompt tokens evaluated at 61.7 per second, 22 tokens generated at 51.2 per second, in milliseconds.

The docs list what differs from OpenAI's service: no API key is needed (the `Authorization` header is ignored); function calling works "with llama.cpp for compatible models"; vision works with multi-modal models; JSON mode uses `response_format`; log probabilities are supported; and token counts come from the model's own tokenizer, which "may differ from OpenAI's".

Other paths reach the same engine. `/v1/chat/completions` is an alias of `/engines/v1/chat/completions`, and `/engines/llama.cpp/v1/…` names the engine, which the docs suggest "when running multiple inference engines":

```console runnable
$ curl -s http://localhost:12434/engines/llama.cpp/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"user","content":"Say hi."}],"max_tokens":6,"temperature":0}' | jq -c '.choices[0].message'
{"role":"assistant","content":"Hello, I'm here to"}
```

The older **completions** endpoint takes raw text and continues it, with no chat template:

```console runnable
$ curl -s http://localhost:12434/engines/v1/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","prompt":"The capital of France is","max_tokens":5,"temperature":0}' | jq -c '{object, text: .choices[0].text, finish_reason: .choices[0].finish_reason}'
{"object":"text_completion","text":" Paris.\n\nParis","finish_reason":"length"}
```

Paris, this time: the same model that said Ottawa in a chat gets it right as a sentence to finish. `finish_reason` is `length` because five tokens ran out mid-thought.

Errors are plain. A model that is not pulled:

```console runnable
$ curl -s http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/nope","messages":[{"role":"user","content":"hi"}]}' -w '\n%{http_code}'
error while getting model: get model '"ai/nope"': model not found

404
```

The API does not pull on demand; only the CLI's `run` does.

## Streaming

With `"stream": true`, the answer arrives as it is generated, as server-sent events: lines that start with `data: `, each holding a JSON chunk, and a last `data: [DONE]`:

```console runnable
$ curl -sN http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"user","content":"Count to 3."}],"max_tokens":12,"temperature":0,"stream":true}'
data: {"choices":[{"finish_reason":null,"index":0,"delta":{"role":"assistant","content":null}}],"created":1790642869,"id":"chatcmpl-WFnQrqZ6ZHW8No1x895GoC84EwGC2IxQ","model":"/models/bundles/sha256/354bf30d…/model/model.gguf","system_fingerprint":"b9879-72874f559","object":"chat.completion.chunk"}

data: {"choices":[{"finish_reason":null,"index":0,"delta":{"content":"I"}}],…,"object":"chat.completion.chunk"}

data: {"choices":[{"finish_reason":null,"index":0,"delta":{"content":"'m"}}],…,"object":"chat.completion.chunk"}

data: {"choices":[{"finish_reason":null,"index":0,"delta":{"content":" sorry"}}],…,"object":"chat.completion.chunk"}
…
data: {"choices":[{"finish_reason":"length","index":0,"delta":{}}],…,"object":"chat.completion.chunk","timings":{…}}

data: [DONE]
```

(Nine chunks and the repeated fields cut.) Each chunk has a `delta`, the new piece of the message: the first sets the role, then one token each, and the last carries `finish_reason` and the timings. The client joins the `content` pieces. `-N` turns off curl's buffering so the chunks print as they come; this is how `docker model run` shows an answer word by word, and why its recorded requests had `"stream": true`.

## Output you can parse

Asking a model to "reply in JSON" is a request, not a guarantee. `response_format` makes it one, but only in the form the engine enforces. With `{"type":"json_object"}`, as the docs show, neither this model nor a larger one (Qwen3 0.6B) returned JSON here; Qwen3 wrapped it in prose and a Markdown fence. A **JSON schema** did constrain the output:

```console runnable
$ curl -s http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"user","content":"Describe nginx."}],"response_format":{"type":"json_schema","json_schema":{"name":"tool","schema":{"type":"object","properties":{"name":{"type":"string"},"kind":{"type":"string"}},"required":["name","kind"]}}},"max_tokens":60,"temperature":0}' | jq -r '.choices[0].message.content'
{
  "name": "nginx",
  "kind": "service"
}
```

llama.cpp turns the schema into a grammar and allows only tokens that keep the output valid, so the model cannot write anything else. Use `json_schema` when a program reads the answer.

## Tool calls

A **tool** is a function your program offers the model: a name, a description and a JSON schema of its arguments. The model does not run it; it answers with a request to run it, and your program calls the function and sends the result back as a message with the role `tool`. This is how agents work (this module's Docker Agent lesson builds one). The docs say function calling works "with llama.cpp for compatible models", and the model must have been trained for it. SmolLM2 was not, and answered in prose that it has no weather data. Qwen3 0.6B, 484 MB, was:

```console runnable
$ curl -s http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/qwen3:0.6B-Q4_K_M","messages":[{"role":"user","content":"What is the weather in Paris? /no_think"}],"tools":[{"type":"function","function":{"name":"get_weather","description":"Get the weather for a city","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}}}],"max_tokens":200,"temperature":0}' | jq '.choices[0] | {finish_reason, message}'
{
  "finish_reason": "tool_calls",
  "message": {
    "role": "assistant",
    "content": "",
    "tool_calls": [
      {
        "type": "function",
        "function": {
          "name": "get_weather",
          "arguments": "{\"city\": \"Paris\"}"
        },
        "id": "Sx5fAzkTn2b2gXee4PMT46FZLLbfUyBb"
      }
    ]
  }
}
```

- **`finish_reason: tool_calls`**: the model stopped to ask for a tool.
- **`arguments`**: a JSON string, matching the schema, for your program to parse.
- **`id`**: echoed back as `tool_call_id` in the `tool` message that carries the result.
- **`/no_think`**: Qwen3 writes its reasoning between `<think>` tags first unless told not to; this keeps the answer short.

With Qwen3 loaded, the runner container used 1.19 GiB of the node's 1.93, against 370 MiB with SmolLM2. Model size decides memory; unload one model before loading a bigger one.

Log probabilities show how sure the model was of each token and what else it considered:

```console runnable
$ curl -s http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"user","content":"Say yes."}],"max_tokens":1,"temperature":0,"logprobs":true,"top_logprobs":3}' | jq -c '.choices[0].logprobs.content[0] | {token, logprob, top: [.top_logprobs[] | {token, logprob}]}'
{"token":"I","logprob":-1.49563729763031,"top":[{"token":"I","logprob":-1.49563729763031},{"token":"Yes","logprob":-1.8391258716583252},{"token":"You","logprob":-2.9468865394592285}]}
```

A log probability of -1.50 is e^-1.50, about 22%; `Yes` had 16%. At temperature 0 the likeliest wins.

```quiz
id: json-schema
question: "A service parses the model's answer with a JSON parser, and sometimes gets prose. Which request change makes the output valid JSON every time?"
options:
  - text: "Add response_format with type json_schema and the schema of the object"
    correct: true
  - text: "Add a system message saying Reply only in JSON"
    why: "That asks; nothing stops the model from adding prose, as the models here did."
  - text: "Set temperature to 0"
    why: "The same answer every time, but not necessarily JSON."
  - text: "Add response_format with type json_object"
    why: "Neither model here returned JSON with it; the schema form was enforced."
explain: "With a schema, llama.cpp only lets the model produce tokens that keep the output valid. `max_tokens` can still cut it short, so check `finish_reason` too."
```

## Embeddings

An **embedding** is a list of numbers that stands for the meaning of a text, so that similar texts get nearby lists. Search and RAG (retrieval-augmented generation: find the relevant documents, then give them to a chat model) are built on them. They need a model trained to make them; a chat model refuses:

```console runnable
$ curl -s http://localhost:12434/engines/v1/embeddings -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","input":"hello"}' -w '\n%{http_code}'
{"error":{"code":400,"message":"Pooling type 'none' is not OAI compatible. Please use a different pooling type","type":"invalid_request_error"}}
400
```

**Pooling** is how per-token vectors become one vector per text; a chat model's file declares none. `ai/nomic-embed-text-v1.5` (274 MB) declares one, `nomic-bert.pooling_type: 1` (mean), and 768 numbers per text, `nomic-bert.embedding_length: 768`, as `docker model show --remote` printed in the last lesson:

```console runnable
$ docker model pull ai/nomic-embed-text-v1.5
…
Model pulled successfully
$ curl -s localhost:12434/engines/v1/embeddings -H 'Content-Type: application/json' -d '{"model":"ai/nomic-embed-text-v1.5","input":["a container is a process","an image is a template"]}' | jq -c '{object, model, n: (.data|length), dims: (.data[0].embedding|length), first3: .data[0].embedding[0:3], usage}'
{"object":"list","model":"ai/nomic-embed-text-v1.5","n":2,"dims":768,"first3":[0.01872214674949646,0.030666736885905266,-0.12720870971679688],"usage":{"prompt_tokens":14,"total_tokens":14}}
$ docker model ps
MODEL NAME             BACKEND    MODE       UNTIL
nomic-embed-text-v1.5  llama.cpp  embedding  4 minutes from now
```

`input` takes one string or a list; `data` has one entry per input, each with an `embedding` of 768 numbers, in order. The model was loaded in `embedding` mode. The docs' table of models recommends `ai/all-minilm` for embeddings, but Docker Hub answers 404 for that repository; search the Hub for `embed`, as the last lesson did.

## The Anthropic dialect

`/anthropic/v1/messages` and its alias `/v1/messages` take the Anthropic Messages shape: `max_tokens` is required, `system` is a top-level string rather than a message, and `stop_sequences` and `top_k` are accepted. The answer's `content` is a list of blocks:

```console runnable
$ curl -s http://localhost:12434/anthropic/v1/messages -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","max_tokens":30,"messages":[{"role":"user","content":"Say hi."}]}' | jq .
{
  "id": "chatcmpl-3kR2jnSAuDGs1TEd0hnq7GLpvZm6dV8H",
  "type": "message",
  "role": "assistant",
  "content": [
    {
      "type": "text",
      "text": "Hello! I'm happy to assist you with any questions or requests you may have. What can I help you with today?"
    }
  ],
  "model": "/models/bundles/sha256/354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9/model/model.gguf",
  "stop_reason": "end_turn",
  "stop_sequence": null,
  "usage": {
    "cache_read_input_tokens": 24,
    "input_tokens": 9,
    "output_tokens": 26
  }
}
$ curl -s http://localhost:12434/anthropic/v1/messages/count_tokens -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"user","content":"How many tokens is this?"}]}'
{"input_tokens":36}
```

`stop_reason: end_turn` is Anthropic's `finish_reason: stop`. `count_tokens` counts a request without running it: 36 tokens, the question wrapped in the chat template. Claude Code uses this dialect, which is why the docs point it at the bare base URL (below).

## The Ollama dialect

Ollama's API lives under `/api`. Options go in an `options` object with Ollama's names (`num_predict` for `max_tokens`), and `"stream": false` asks for one JSON object, since Ollama streams by default:

```console runnable
$ curl -s http://localhost:12434/api/chat -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"user","content":"Say hi."}],"stream":false,"options":{"temperature":0,"num_predict":20}}' | jq .
{
  "model": "ai/smollm2:360M-Q4_K_M",
  "created_at": "2026-09-29T00:47:51.527018554Z",
  "message": {
    "role": "assistant",
    "content": "Hello, I'm here to assist you with any questions or requests you may have. What can I"
  },
  "done": true
}
$ curl -s http://localhost:12434/api/generate -d '{"model":"ai/smollm2:360M-Q4_K_M","prompt":"Say hi.","stream":false,"options":{"temperature":0,"num_predict":10}}' | jq -c .
{"model":"ai/smollm2:360M-Q4_K_M","created_at":"2026-09-29T00:47:51.738135013Z","response":"Hello, I'm here to assist you with any","done":true}
$ curl -s http://localhost:12434/api/tags | jq -c '.models[] | {name, digest, details}'
{"name":"docker.io/ai/smollm2:360M-Q4_K_M","digest":"sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9","details":{"format":"gguf","family":"llama","families":["llama"],"parameter_size":"361.82 M","quantization_level":"IQ2_XXS/Q4_K_M"}}
$ curl -s http://localhost:12434/api/ps
{"models":[{"name":"docker.io/ai/smollm2:360M-Q4_K_M","model":"docker.io/ai/smollm2:360M-Q4_K_M","size":0,"digest":"sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9","expires_at":"2026-09-29T00:52:51.738114846Z"}]}
$ curl -s http://localhost:12434/api/version
{"version":"0.1.0"}
```

`/api/tags` lists models, `/api/show` describes one, `/api/ps` shows what is loaded and when it expires (five minutes after the last request, as `docker model ps` said), and `/api/version` answers the version check Ollama clients make. The docs also list `/api/embeddings`, but this runner, v1.2.8, answered `404 page not found` for it and for `/api/embed`: make embeddings through `/engines/v1/embeddings`.

```quiz
id: api-ollama-embeddings
question: "A tool built for Ollama calls `/api/embeddings` against Model Runner and gets `404 page not found`. What is going on?"
options:
  - text: "The docs list it, but this runner does not implement it - nor `/api/embed` - so embeddings have to go through `/engines/v1/embeddings`"
    correct: true
  - text: "Embeddings need the `options` object, and a missing one returns 404"
    why: "A bad request would not be a 404 on the path, and the same call to the OpenAI path works."
  - text: "The model is a completion model, so the embeddings route is hidden for it"
    why: "The route is absent regardless of model; the lesson's embeddings work on the other path."
  - text: "`/api/embeddings` needs `\"stream\": false`, since Ollama streams by default"
    why: "That default is real and matters for `/api/chat`, but it does not produce a 404."
explain: "Two other Ollama-shaped details that do work: options go in an `options` object under Ollama's own names - `num_predict` where OpenAI says `max_tokens` - and `\"stream\": false` is needed for a single JSON object because Ollama streams by default. `/api/tags`, `/api/show`, `/api/ps` and `/api/version` are all answered, the last specifically for the version check Ollama clients make."
```

## The native endpoints

The CLI itself talks to these, and so can you (the docs list `POST /models/create`, `GET /models`, and `GET` and `DELETE /models/{namespace}/{name}`):

```console runnable
$ curl -s http://localhost:12434/models | jq -c '.[] | {id, tags}'
{"id":"sha256:354bf30d0aa3af413d2aa5ae4f23c66d78980072d1e07a5b0d776e9606a2f0b9","tags":["docker.io/ai/smollm2:360M-Q4_K_M"]}
$ curl -s http://localhost:12434/engines/v1/models/ai/smollm2:360M-Q4_K_M | jq -c .
{"id":"docker.io/ai/smollm2:360M-Q4_K_M","object":"model","created":1742816981,"owned_by":"docker","dmr":{"architecture":"llama","parameters":"361.82 M","quantization":"IQ2_XXS/Q4_K_M","size":"256.35 MiB"}}
$ docker model tag ai/smollm2:360M-Q4_K_M lab/doomed:1 && curl -s -X DELETE http://localhost:12434/models/lab/doomed:1 -w '%{http_code}\n'
Model "ai/smollm2:360M-Q4_K_M" tagged successfully with "lab/doomed:1"
[{"Untagged":"docker.io/lab/doomed:1"}]
200
$ curl -s http://localhost:12434/engines/status
{"diffusers":"Not Installed","llama.cpp":"Running: llama.cpp 72874f559","mlx":"Not Installed: only supported on Apple Silicon","sglang":"Not Installed: package not installed","vllm":"Not Installed: binary not found"}
```

`POST /models/create` with `{"from": "ai/smollm2:360M-Q4_K_M"}` pulls, streaming progress messages such as `Using cached model: 256.35 MiB`. Anything that can reach the port can call these too, including `DELETE`: the API has no authentication.

```quiz
id: api-no-auth-delete
question: "`curl -X DELETE http://localhost:12434/models/lab/doomed:1` returns 200 and untags the model. What does that tell you about exposing port 12434?"
options:
  - text: "That the API has no authentication at all: anything that can reach the port can manage models, not just ask questions"
    correct: true
  - text: "Nothing - DELETE is allowed only from localhost, which is why it worked"
    why: "There is no such restriction. The port is reachable from containers over the bridge address too."
  - text: "That management calls need the CLI's credentials, which curl inherited from the Docker config"
    why: "No credentials were sent. The CLI simply calls the same unauthenticated endpoints."
  - text: "That DELETE only removes a tag, so the exposure is harmless"
    why: "Untagging is the mild case. `POST /models/create` pulls, and reaching the port is enough for all of it."
explain: "So a runner reachable over a network answers anyone who can reach it. Put it behind TLS and a firewall, or behind a proxy that checks a key - and remember `/engines/status` will also tell a caller exactly which engines the machine has."
```

## From containers

On an Engine, containers on the default bridge reach the runner at the gateway's address, and not at `localhost`, which inside a container is the container itself:

```console runnable
$ docker run --rm curlimages/curl -s http://172.17.0.1:12434/engines/v1/models | head -c 120
{"object":"list","data":[{"id":"docker.io/ai/smollm2:360M-Q4_K_M","object":"model","created":1742816981,"owned_by":"dock
$ docker run --rm curlimages/curl -s -m 5 http://localhost:12434/engines/v1/models
$ echo $?
7
```

Exit code 7 is curl's "failed to connect". An address in an app's configuration is brittle, so the docs suggest the Desktop name everywhere, made to work on an Engine with an extra hosts entry. `host-gateway` is the Engine's special value for "the host", which here resolves to the default bridge's gateway:

```console runnable
$ docker run --rm curlimages/curl -s -m 5 http://model-runner.docker.internal:12434/engines/v1/models
$ echo $?
6
$ docker run --rm --add-host model-runner.docker.internal:host-gateway alpine cat /etc/hosts
127.0.0.1	localhost
…
172.17.0.1	model-runner.docker.internal
172.17.0.3	08c94f425a54
$ docker network create labnet >/dev/null
$ docker run --rm --network labnet --add-host model-runner.docker.internal:host-gateway curlimages/curl -s -m 5 http://model-runner.docker.internal:12434/engines/v1/models | head -c 120
{"object":"list","data":[{"id":"docker.io/ai/smollm2:360M-Q4_K_M","object":"model","created":1742816981,"owned_by":"dock
```

Exit code 6 is "could not resolve host": without the entry, the name means nothing on an Engine. With it, `/etc/hosts` maps the name to `172.17.0.1`, and it works from a user-defined network too, whose own gateway is another address: the packets go to the host, which owns `172.17.0.1`. In Compose the same entry is `extra_hosts: ["model-runner.docker.internal:host-gateway"]`, the docs' advice for when "The `172.17.0.1` interface may not be available by default to containers within a Compose project". Note the port: Desktop serves the name on port 80, an Engine on 12434.

```command
id: add-host
question: "Run a throwaway curlimages/curl container that lists Model Runner's models through the name model-runner.docker.internal on port 12434, on Docker Engine."
accept:
  - docker run --rm --add-host model-runner.docker.internal:host-gateway curlimages/curl -s http://model-runner.docker.internal:12434/engines/v1/models
  - docker run --rm --add-host=model-runner.docker.internal:host-gateway curlimages/curl -s http://model-runner.docker.internal:12434/engines/v1/models
  - docker run --rm --add-host model-runner.docker.internal:host-gateway curlimages/curl http://model-runner.docker.internal:12434/engines/v1/models
pattern: '^docker run --rm --add-host[ =]model-runner\.docker\.internal:host-gateway curlimages/curl( -s)? http://model-runner\.docker\.internal:12434/engines/v1/models$'
placeholder: docker run --rm …
```

## SDKs and tools

Anything built for OpenAI takes a base URL and a key. The key is ignored, but most clients refuse an empty one. From the docs, Python and Node:

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://localhost:12434/engines/v1",
    api_key="not-needed"  # DMR doesn't require an API key
)

response = client.chat.completions.create(
    model="ai/smollm2",
    messages=[
        {"role": "user", "content": "Hello!"}
    ]
)

print(response.choices[0].message.content)
```

```javascript
import OpenAI from 'openai';

const client = new OpenAI({
  baseURL: 'http://localhost:12434/engines/v1',
  apiKey: 'not-needed',
});
```

The docs give the base URL for each kind of client: `http://localhost:12434/engines/v1` for OpenAI clients, and the bare `http://localhost:12434` for Anthropic and Ollama clients, which add their own `/v1/messages` or `/api/…`. Their integration page configures these tools, all with a model such as `ai/qwen2.5-coder`:

| Tool | What to set (from the docs) |
| --- | --- |
| Cline (VS Code) | Provider **OpenAI Compatible**, Base URL `http://localhost:12434/engines/v1` with no trailing slash, API key `not-needed` |
| Continue | In `~/.continue/config.json`, `"provider": "openai"` with `apiBase` `…/engines/v1`, or `"provider": "ollama"` with `apiBase` `http://localhost:12434` |
| Cursor | **Override OpenAI Base URL** `…/engines/v1`, key `not-needed`; some features need models with function calling |
| Zed | `language_models.openai.api_url` `…/engines/v1` with `available_models` in `~/.config/zed/settings.json` |
| Aider | `OPENAI_API_BASE=…/engines/v1`, `OPENAI_API_KEY=not-needed`, `aider --model openai/ai/qwen2.5-coder` |
| LangChain, LlamaIndex | `ChatOpenAI` or `OpenAILike` with `base_url` or `api_base` `…/engines/v1` |
| OpenCode | A provider with `"npm": "@ai-sdk/openai-compatible"` and `baseURL` `http://localhost:12434/v1` in `opencode.json` |
| Claude Code | `ANTHROPIC_BASE_URL=http://localhost:12434 claude --model qwen2.5-coder` |

The docs' tip on context: many models default to 4,096 tokens, "which is limiting for coding tasks"; either repackage one with a larger context (next lesson) or choose one that ships with 128K, such as `ai/qwen2.5-coder`. And their recommendations by use case: `ai/qwen3-coder` for code completion, `ai/devstral-small-2` for agentic coding, `ai/llama3.2` as a general assistant, `ai/smollm2` for small and fast.

`docker model launch` does the configuring for some apps. Without arguments it lists them; `--config` prints the settings it would use, and `--dry-run` the command:

```console runnable
$ docker model launch
Supported apps:

  anythingllm     RAG platform with Docker Model Runner provider
  claude          Claude Code AI assistant (not installed)
  codex           Codex CLI (not installed)
  openclaw        Open Claw AI assistant (not installed)
  opencode        Open Code AI code editor (not installed)
  openwebui       Open WebUI for models

Usage: docker model launch [APP] [-- APP_ARGS...]
$ docker model launch claude --config
Configuration for claude (host app):
  Environment:
    ANTHROPIC_BASE_URL=http://127.0.0.1:12434/anthropic
    ANTHROPIC_API_KEY=sk-docker-model-runner
$ docker model launch codex --config
Configuration for codex (host app):
  Environment:
    OPENAI_API_BASE=http://127.0.0.1:12434/v1
    OPENAI_BASE_URL=http://127.0.0.1:12434/v1
    OPENAI_API_BASE_URL=http://127.0.0.1:12434/v1
    OPENAI_API_KEY=sk-docker-model-runner
    OPEN_AI_KEY=sk-docker-model-runner
$ docker model launch openwebui --dry-run
Would run: docker run --rm -p 3000:8080 -v openwebui_data:/app/backend/data -e OPENAI_API_BASE=http://172.17.0.1:12434/engines/v1 -e OPENAI_BASE_URL=http://172.17.0.1:12434/engines/v1 -e OPENAI_API_BASE_URL=http://172.17.0.1:12434/engines/v1 -e OPENAI_API_KEY=sk-docker-model-runner -e OPEN_AI_KEY=sk-docker-model-runner -e WEBUI_AUTH=false ghcr.io/open-webui/open-webui:latest
```

- **Host apps** (`claude`, `codex`, `opencode`, `openclaw`) run on the host with these variables set; `(not installed)` means the program is not on the `PATH`. Arguments after `--` go to the app, as in `docker model launch claude -- --help`, and `--model` picks the model for OpenCode.
- **Container apps** (`openwebui`, `anythingllm`) run as containers, so their base URL uses `172.17.0.1`. `--port` changes the host port, `--image` the image, and `--detach` runs it in the background.
- Every popular name for the base-URL and key variables is set, since tools disagree on which they read.

`docker model skills` writes a skill (instructions an AI coding assistant reads) about Model Runner into Claude Code's, Codex's or OpenCode's skills folder with `--claude`, `--codex` or `--opencode`, or anywhere with `--dest`:

```console runnable
$ docker model skills --dest /home/learner/dm/skills
Installed Docker Model Runner skills to /home/learner/dm/skills
$ find /home/learner/dm/skills
/home/learner/dm/skills
/home/learner/dm/skills/docker-model-runner
/home/learner/dm/skills/docker-model-runner/references
/home/learner/dm/skills/docker-model-runner/references/docker-model-guide.md
/home/learner/dm/skills/docker-model-runner/SKILL.md
```

**Open WebUI** is a chat interface in the browser. The docs' Compose file points it at the Ollama dialect:

```yaml
services:
  open-webui:
    image: ghcr.io/open-webui/open-webui:main
    ports:
      - "3000:8080"
    environment:
      - OLLAMA_BASE_URL=http://host.docker.internal:12434
      - WEBUI_AUTH=false
    extra_hosts:
      - "host.docker.internal:host-gateway"
    volumes:
      - open-webui:/app/backend/data

volumes:
  open-webui:
```

`OLLAMA_BASE_URL` is the runner's bare base URL; `OPENAI_API_BASE_URL` with `…/engines/v1` and `OPENAI_API_KEY` uses the OpenAI dialect instead. `WEBUI_AUTH=false` skips the login, which the docs turn back on for more than one user (the first visitor then creates the admin account). On an Engine, the docs use `172.17.0.1:12434` or `network_mode: host` with `localhost:12434`. Models appear with their `ai/` names; if none do, their troubleshooting starts with `curl http://localhost:12434/api/tags`.

Last, the docs' GitHub Actions example installs `docker-model-plugin` from Docker's apt repository on an `ubuntu-latest` runner, pulls `ai/smollm2:360M-Q4_K_M`, calls `/engines/llama.cpp/v1/chat/completions` with `"temperature": 0` and `"top_k": 1`, checks that the answer contains "hello", and removes the model: a model in CI, tested like any other dependency.

```task
id: asker-network
title: A container that finds the model by name
goal: |
  An app will run in containers on its own network and read its model's address as `http://model-runner.docker.internal:12434`, the name Docker Desktop provides. This node runs Docker Engine, where that name means nothing yet.

  Create a network named `ai`, and run a long-lived container named `asker` from `alpine:3.22` on it (`sleep infinity` keeps it running), in which that URL reaches Model Runner. Do not use `--network host`.
hints:
  - "`--add-host NAME:host-gateway` adds a line to the container's /etc/hosts."
  - "On an Engine, host-gateway is the default bridge's gateway, where the runner listens."
  - "Test with `docker exec asker wget -qO- http://model-runner.docker.internal:12434/engines/v1/models`."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  docker rm -f -v asker >/dev/null 2>&1
  docker network rm ai >/dev/null 2>&1
  docker pull -q alpine:3.22 >/dev/null 2>&1 || true
checks:
  - name: asker runs on the network ai
    run: docker inspect asker --format '{{.State.Status}} {{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}'
    expect: running ai
  - name: The Desktop name reaches Model Runner from inside asker
    run: docker exec asker wget -qO- -T 5 http://model-runner.docker.internal:12434/engines/v1/models | jq -r '.data[].id' | grep -cx 'docker.io/ai/smollm2:360M-Q4_K_M'
    expect: "1"
solution: |
  docker network create ai
  docker run -d --name asker --network ai --add-host model-runner.docker.internal:host-gateway alpine:3.22 sleep infinity
  docker exec asker wget -qO- http://model-runner.docker.internal:12434/engines/v1/models
```

```task
id: short-answer
title: A short, repeatable answer on file
goal: |
  Save the full JSON response of one chat completion to `~/lab/api/answer.json`. Send it to the OpenAI-compatible endpoint for `ai/smollm2:360M-Q4_K_M`, with a system message that asks for one word and a user message of your choice. Make the answer repeatable (temperature 0) and at most 10 tokens long.
hints:
  - "The endpoint is `http://localhost:12434/engines/v1/chat/completions`, with `Content-Type: application/json`."
  - "`max_tokens` caps the answer; `usage.completion_tokens` shows how many it used."
  - "`curl -s … -o ~/lab/api/answer.json` saves the response unchanged."
  - "The last check reads your request back from `docker model requests`, which forgets a model's requests when it unloads after five idle minutes: check soon after sending it, or send it again."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  rm -rf /home/learner/lab/api && mkdir -p /home/learner/lab/api
checks:
  - name: answer.json is a chat completion from the assistant
    run: jq -r '.object + " " + .choices[0].message.role' /home/learner/lab/api/answer.json
    expect: chat.completion assistant
  - name: The answer used at most 10 tokens
    run: jq -r '.usage.completion_tokens <= 10' /home/learner/lab/api/answer.json
    expect: "true"
  - name: The request had a system message, temperature 0 and max_tokens 10 or fewer
    run: docker model requests --model ai/smollm2:360M-Q4_K_M | jq -r '[.[].records[] | select(.url == "/engines/v1/chat/completions") | .request | fromjson | select(.temperature == 0 and .max_tokens <= 10 and .messages[0].role == "system")] | length > 0'
    expect: "true"
solution: |
  curl -s http://localhost:12434/engines/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"ai/smollm2:360M-Q4_K_M","messages":[{"role":"system","content":"Answer in one word."},{"role":"user","content":"What runs containers?"}],"temperature":0,"max_tokens":10}' -o /home/learner/lab/api/answer.json
  jq '{content: .choices[0].message.content, usage}' /home/learner/lab/api/answer.json
```

```task
id: embed-two
title: Embeddings for two sentences
goal: |
  Save embeddings for the two sentences `a container is a process` and `an image is a template`, made in one request by `ai/nomic-embed-text-v1.5`, to `~/lab/api/vectors.json`, as the OpenAI-compatible endpoint returns them.
hints:
  - "Pull the model first: the API does not pull."
  - "The endpoint is `/engines/v1/embeddings`; `input` takes a list."
  - "Each entry in `data` has an `embedding`; this model's have 768 numbers."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model rm ai/nomic-embed-text-v1.5 >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab/api && rm -f /home/learner/lab/api/vectors.json
checks:
  - name: The embedding model is pulled
    run: docker model ls --json | jq -r '.[].tags[]' | grep -cx 'docker.io/ai/nomic-embed-text-v1.5:latest'
    expect: "1"
  - name: vectors.json has two embeddings of 768 numbers from that model
    run: jq -r '[.model, (.data | length), (.data | map(.embedding | length) | unique | join(","))] | join(" ")' /home/learner/lab/api/vectors.json
    expect: ai/nomic-embed-text-v1.5 2 768
solution: |
  docker model pull ai/nomic-embed-text-v1.5
  curl -s http://localhost:12434/engines/v1/embeddings -H 'Content-Type: application/json' -d '{"model":"ai/nomic-embed-text-v1.5","input":["a container is a process","an image is a template"]}' -o /home/learner/lab/api/vectors.json
  jq -c '{model, n: (.data | length), dims: (.data[0].embedding | length)}' /home/learner/lab/api/vectors.json
```

```mistakes Common mistakes
- **`localhost` in a container.** It is the container. Use `172.17.0.1:12434` on an Engine, `model-runner.docker.internal` on Desktop, or the name with `host-gateway` on both.
- **A trailing slash or a missing `/engines/v1`.** OpenAI clients add `/chat/completions` to the base URL; Anthropic and Ollama clients want the bare `http://localhost:12434`.
- **A short model name.** `ai/smollm2` is `ai/smollm2:latest`; the API answers 404 for a model that is not pulled, and never pulls one.
- **Comparing `model` in the response with the request.** llama.cpp returns the GGUF file's path.
- **Trusting "reply in JSON".** Use `response_format` with a `json_schema`, and check `finish_reason` for `length`.
- **Embeddings from a chat model.** It has no pooling; use a model built for embeddings, through `/engines/v1/embeddings`.
- **Expecting tool calls from any model.** Only models trained for them produce `tool_calls`.
```
