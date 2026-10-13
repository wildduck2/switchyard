---
id: models-in-compose
title: Models in Compose
summary: "A Compose file can declare the models an application needs next to its services: Compose pulls them, configures them in Model Runner and hands each service the URL and name in environment variables. Write the models element with a context size and engine flags, bind it with the short and long syntax, see what up and down do to the runner, convert it to Kubernetes with Compose Bridge, and build a provider service of your own to see the protocol underneath."
minutes: 29
objectives:
  - Declare models with the models top-level element, including context_size and runtime_flags
  - Bind a model to a service with the short and long syntax and predict the variable names
  - Explain what docker compose up and down do to Model Runner, and what Compose Bridge generates for models
  - Write a provider service and a provider of your own that sets variables through JSON messages
sources:
  - title: Define AI Models in Docker Compose applications
    url: https://docs.docker.com/ai/compose/models-and-compose/
  - title: Use provider services
    url: https://docs.docker.com/compose/how-tos/provider-services/
  - title: Use Docker Model Runner with Compose Bridge
    url: https://docs.docker.com/compose/bridge/use-model-runner/
  - title: Compose Extensions
    url: https://github.com/docker/compose/blob/main/docs/extension.md
resources:
  - title: "models top-level element"
    url: https://docs.docker.com/reference/compose-file/models/
    kind: reference
    note: "The Compose Specification's definition of models, with every attribute."
  - title: "models attribute of a service"
    url: https://docs.docker.com/reference/compose-file/services/#models
    kind: reference
    note: "The short and long syntax for binding a model to a service."
  - title: "Docker AI app samples"
    url: https://github.com/docker/compose-for-agents
    kind: lab
    note: "Complete Compose applications that use models, MCP and agents together."
---

## Models next to services

The earlier lessons pulled a model, configured it and pointed a container at it by hand. Compose does all three from the file that already describes the application. It needs Compose 2.38 or later (here v5.5.1) and a platform that runs models, such as Model Runner.

```yaml
services:
  app:
    image: alpine
    command: ["sh", "-c", "env | grep -E '_(URL|MODEL)=' | sort; sleep 3600"]
    models:
      - llm
      - embedder
  app2:
    image: alpine
    command: ["sh", "-c", "env | grep -E '^AI_' | sort; sleep 3600"]
    models:
      llm:
        endpoint_var: AI_URL
        model_var: AI_NAME
models:
  llm:
    model: ai/smollm2:360M-Q4_K_M
    context_size: 2048
    runtime_flags:
      - "--temp"
      - "0"
  embedder:
    model: ai/nomic-embed-text-v1.5
```

- **`models:` at the top level** lists the models, each under a name of your choice. The docs' attributes:
  - **`model`** (required): "The OCI artifact identifier for the model. This is what Compose pulls and runs via the model runner" (from the docs).
  - **`context_size`**: the context, as `docker model configure --context-size` sets it.
  - **`runtime_flags`**: "A list of raw command-line flags passed to the inference engine when the model is started" (from the docs). Each flag and each value is its own item, so `--temp 0` is two.
  - **`x-*`** attributes: extensions for a particular platform, which others ignore.
- **`models:` in a service** binds models to it, in one of two forms:
  - **Short syntax**, a list of names: the service gets `<NAME>_URL` and `<NAME>_MODEL`, the name upper-cased, with `-` turned into `_` (the docs' `embedding-model` gives `EMBEDDING_MODEL_URL` and `EMBEDDING_MODEL_MODEL`).
  - **Long syntax**, a map: `endpoint_var` and `model_var` name the two variables yourself.

`docker compose config` shows how Compose reads the file:

```console runnable
$ docker compose config
name: ai
services:
  app:
    command:
      - sh
      - -c
      - env | grep -E '_(URL|MODEL)=' | sort; sleep 3600
    image: alpine
    models:
      embedder: null
      llm: null
    networks:
      default: null
  app2:
    …
    models:
      llm:
        endpoint_var: AI_URL
        model_var: AI_NAME
    …
networks:
  default:
    name: ai_default
models:
  embedder:
    model: ai/nomic-embed-text-v1.5
  llm:
    model: ai/smollm2:360M-Q4_K_M
    context_size: 2048
    runtime_flags:
      - --temp
      - "0"
```

(Parts of `app2` cut.) The short syntax became a map whose entries are `null`: a binding with the default variable names. The flag's value is a quoted string, `"0"`, because every item of `runtime_flags` is a string.

```quiz
id: runtime-flags-items
question: "You want llama.cpp started with `--temp 0`. How does that go in `runtime_flags`?"
options:
  - text: "As two items, `- \"--temp\"` then `- \"0\"`, because the list is raw command-line arguments"
    correct: true
  - text: "As one item, `- \"--temp 0\"`, which the engine splits on the space"
    why: "Nothing splits it. The engine would receive a single argument spelled `--temp 0`."
  - text: "As a map, `--temp: 0`, like `environment`"
    why: "`runtime_flags` is a list of strings, not a mapping."
  - text: "It does not: `--temp` is set by `context_size` and cannot be passed here"
    why: "`context_size` is its own attribute; the engine's sampling flags only reach it through `runtime_flags`."
explain: "\"A list of raw command-line flags passed to the inference engine when the model is started\" (from the docs), so each flag and each value is its own item. `docker compose config` shows the value as the quoted string `\"0\"`, since every item is a string."
```

## What up does

```console runnable
$ docker compose up -d
 embedder Pulling
 llm Pulling
 llm Pulled
 llm Configuring
 embedder Pulled
 embedder Configuring
 llm Configured
 embedder Configured
 Network ai_default Creating
 …
 Container ai-app2-1 Started
 Container ai-app-1 Started
$ docker compose logs --no-log-prefix app app2
EMBEDDER_MODEL=ai/nomic-embed-text-v1.5
EMBEDDER_URL=http://172.17.0.1:12434/v1/
LLM_MODEL=ai/smollm2:360M-Q4_K_M
LLM_URL=http://172.17.0.1:12434/v1/
AI_NAME=ai/smollm2:360M-Q4_K_M
AI_URL=http://172.17.0.1:12434/v1/
```

(Nine network and container lines cut.) The models come first: each is **pulled** into Model Runner's store and **configured**, and only then are the containers created. Then:

- **Every URL is the same**, `http://172.17.0.1:12434/v1/`, the runner as containers on this Engine reach it, ending in `/v1/` so an OpenAI client can use it as its base URL. The model's name tells the runner which model a request is for. On Desktop the address differs; read the variable rather than writing the address into the app.
- **`app` got `LLM_*` and `EMBEDDER_*`**, the short syntax's names, and **`app2` only `AI_URL` and `AI_NAME`**.
- The variables are ordinary environment in the container's configuration:

  ```console runnable
  $ docker inspect ai-app-1 --format '{{json .Config.Env}}'
  ["LLM_MODEL=ai/smollm2:360M-Q4_K_M","LLM_URL=http://172.17.0.1:12434/v1/","EMBEDDER_MODEL=ai/nomic-embed-text-v1.5","EMBEDDER_URL=http://172.17.0.1:12434/v1/","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
  ```

"Configuring" is `docker model configure`, done by Compose:

```console runnable
$ docker model configure show | jq -c '.[] | {Model, Mode, Config}'
{"Model":"docker.io/ai/smollm2:360M-Q4_K_M","Mode":"completion","Config":{"context-size":2048,"runtime-flags":["--temp","0"]}}
{"Model":"docker.io/ai/nomic-embed-text-v1.5:latest","Mode":"completion","Config":{}}
```

The same configuration a `docker model configure --context-size 2048 ai/smollm2:360M-Q4_K_M -- --temp 0` makes, and it replaces whatever was there. Because the runner forgets configurations when it restarts (the third lesson), letting Compose set them on every `up` is the reliable way to keep them. From inside a container, the URL answers as the API lesson showed:

```console runnable
$ docker compose exec app sh -c 'wget -qO- $LLM_URL/models' | head -c 300
{"object":"list","data":[{"id":"docker.io/ai/smollm2:360M-Q4_K_M","object":"model","created":1742816981,"owned_by":"docker","dmr":{"architecture":"llama","parameters":"361.82 M","quantization":"IQ2_XXS/Q4_K_M","size":"256.35 MiB"}},{"id":"docker.io/ai/nomic-embed-text-v1.5:latest","object":"model","
```

`docker compose down` removes the containers and the network, and leaves the models: `docker model ls -q` listed the same IDs afterwards. Remove them with `docker model rm` when you are done.

```quiz
id: model-urls-identical
question: "A service bound to two models gets `LLM_URL` and `EMBEDDER_URL`, and both are `http://172.17.0.1:12434/v1/`. Is that a bug?"
options:
  - text: "No. One runner serves every model at one OpenAI-compatible base URL, and the `_MODEL` variable is what selects the model per request"
    correct: true
  - text: "Yes: each model should get its own port, and the duplicate means the second binding was ignored"
    why: "Both bindings are present; `docker inspect` shows all four variables. Models are not served on separate ports."
  - text: "No, but only because both models are the same size and share an engine"
    why: "They are different models on different engines' terms; the shared endpoint is the runner's API, not a consequence of their size."
  - text: "Yes: `/v1/` means the URL is incomplete and the app must append the model name"
    why: "`/v1/` is the OpenAI base URL an SDK expects. The model name goes in the request body, not the path."
explain: "The address itself differs between platforms - it is the runner as containers on this Engine reach it, and Desktop's differs - which is the reason to read `LLM_URL` at runtime instead of writing an address into the application."
```

```quiz
id: compose-configures-every-up
question: "The runner forgets model configurations when it restarts. What does that make `docker compose up` worth?"
options:
  - text: "It re-applies them: `up` configures every model in the file before starting containers, so the settings come back with the application"
    correct: true
  - text: "Nothing: Compose reads configurations but never writes them"
    why: "The `Configuring` and `Configured` lines in `up`'s output are Compose running `docker model configure`."
  - text: "Nothing, because Compose stores its settings in the project rather than in the runner"
    why: "`docker model configure show` lists exactly what Compose wrote, outside any project."
  - text: "It makes them permanent, since Compose marks them as managed"
    why: "There is no such mark. They last until the runner forgets them or something else replaces them."
explain: "`up` pulls and configures every model first, and only then creates the containers, so a container never starts against an unconfigured model. `docker compose down` removes the containers and the network but leaves the models in the store; `docker model rm` is what removes those."
```

## Configurations from the docs

The docs give `models` blocks for common cases, all built from the flags of the third lesson:

| Case | `context_size` | `runtime_flags` |
| --- | --- | --- |
| Development | 4096 | `--verbose`, `--verbose-prompt`, `--log-prefix`, `--log-timestamps`, `--log-colors` |
| Conservative, reasoning off | 4096 | `--temp 0.1`, `--top-k 1`, `--reasoning-budget 0` |
| Creative | 4096 | `--temp 1`, `--top-p 0.9` |
| Highly deterministic | 4096 | `--temp 0`, `--top-k 1` |
| Concurrent processing | 2048 | `--threads 8`, `--mlock` |
| Rich vocabulary | 4096 | `--temp 0.1`, `--top-p 0.9` |
| Embeddings | 2048 | `--embeddings` |

For the last, the docs say: "When using embedding models with the `/v1/embeddings` endpoint, you must include the `--embeddings` runtime flag for the model to be properly configured" (from the docs). The embedder above had none and Compose stored an empty completion-mode configuration for it; the API lesson's embeddings worked with no configuration at all, so treat the flag as the documented way and test your own model.

```quiz
id: embeddings-flag
question: "The docs say an embedding model needs the `--embeddings` runtime flag \"for the model to be properly configured\", yet this course's embeddings worked through `/v1/embeddings` with no configuration at all. What do you do?"
options:
  - text: "Set the flag as documented, and test your own model either way, since the behaviour without it is not something to rely on"
    correct: true
  - text: "Leave it out: the measurement disproves the documentation"
    why: "One model answering without it does not make it unnecessary for others, or for later versions."
  - text: "Set the flag and skip testing, because the documented path is guaranteed"
    why: "The documented path is the right default, but this lesson just showed the documentation and the behaviour disagreeing."
  - text: "Use `context_size: 2048` instead, which turns on embedding mode"
    why: "`context_size` sizes the context. It says nothing about which endpoints the model serves."
explain: "Compose stored an empty completion-mode configuration for the unflagged embedder, and the endpoint answered anyway. Both facts are in this lesson; the documented flag is the one to write down."
```

## Portability and Compose Bridge

The `models` element is part of the Compose Specification, so other platforms can implement it their own way, such as a managed AI service in a cloud. Their options go in `x-` attributes, as in the docs' example:

```yaml
models:
  llm:
    model: ai/smollm2
    # Cloud-specific configurations
    x-cloud-options:
      - "cloud.instance-type=gpu-small"
      - "cloud.region=us-west-2"
```

Compose Bridge ([[compose-in-depth]]) is one such platform: it turns `models` into Kubernetes objects. A one-service project:

```yaml
services:
  bot:
    image: alpine:3.22
    command: ["sleep", "infinity"]
    models:
      llm:
        endpoint_var: LLM_BASE
        model_var: LLM_NAME
models:
  llm:
    model: ai/smollm2:360M-Q4_K_M
    context_size: 2048
```

```console runnable
$ docker compose bridge convert -y
…
Kubernetes resource model-runner-configmap.yaml created
Kubernetes resource model-runner-deployment.yaml created
Kubernetes resource model-runner-service.yaml created
Kubernetes resource model-runner-volume-claim.yaml created
Kubernetes resource kustomization.yaml created
$ find out -type f | sort
out/base/0-cap13-namespace.yaml
out/base/bot-deployment.yaml
out/base/default-network-policy.yaml
out/base/kustomization.yaml
out/overlays/desktop/bot-deployment.yaml
out/overlays/desktop/kustomization.yaml
out/overlays/model-runner/kustomization.yaml
out/overlays/model-runner/model-runner-configmap.yaml
out/overlays/model-runner/model-runner-deployment.yaml
out/overlays/model-runner/model-runner-service.yaml
out/overlays/model-runner/model-runner-volume-claim.yaml
$ grep -rn -A1 'LLM_' out
out/base/bot-deployment.yaml:34:                    - name: LLM_BASE
out/base/bot-deployment.yaml-35-                      value: "http://docker-model-runner/engines/v1/"
out/base/bot-deployment.yaml:36:                    - name: LLM_NAME
out/base/bot-deployment.yaml-37-                      value: "ai/smollm2:360M-Q4_K_M"
--
out/overlays/desktop/bot-deployment.yaml:14:                    - name: LLM_BASE
out/overlays/desktop/bot-deployment.yaml-15-                      value: "http://host.docker.internal:12434/engines/v1/"
```

(The project was named `cap13`, and earlier lines of the conversion cut.) The variables survive, with two ways to reach a runner:

- **`base`** points `LLM_BASE` at `http://docker-model-runner/engines/v1/`, a Service that `base` does not contain.
- **The `model-runner` overlay** adds it: a Deployment of `docker/model-runner:latest` with the models on a PersistentVolumeClaim, a ClusterIP Service `docker-model-runner` on port 80 forwarding to 12434, readiness and liveness probes on `/engines/status`, an init container that opens the models directory's permissions, and a `model-init` sidecar that pre-pulls every model listed in a ConfigMap through the native API:

  ```yaml
  - name: model-init
    image: curlimages/curl:8.14.1
    command: ["/bin/sh", "-c"]
    args:
      - |
        set -ex
        MODEL_RUNNER=http://localhost:12434
        echo "Pre-pulling models..."
        while IFS= read -r model; do
          if [ -n "$model" ]; then
            echo "Pulling model: $model"
            curl -d "{\"from\": \"$model\"}" "$MODEL_RUNNER"/models/create
          fi
        done < /config/models
        echo "Model pre-pull complete"
        tail -f /dev/null
  ```

  The container shares the Pod's network, so `localhost:12434` is the runner, and `POST /models/create` with `{"from": …}` is the pull the API lesson showed.
- **The `desktop` overlay** patches `LLM_BASE` to `http://host.docker.internal:12434/engines/v1/`, the runner Desktop already has, and deploys none.

`context_size: 2048` appears nowhere in the output: `grep -rn 2048 out` finds nothing and exits with status 1. The runner in the cluster starts the model with its defaults. The Helm transformation (`-t docker/compose-bridge-helm`) makes the choice a value, as the docs describe:

```console runnable
$ grep -n -A6 '^modelRunner' helm/values.yaml
23:modelRunner:
24-    # Set to false for Docker Desktop (uses host instance)
25-    # Set to true for standalone Kubernetes clusters
26-    enabled: false
27-    # Endpoint used when enabled=false (Docker Desktop)
28-    hostEndpoint: "http://host.docker.internal:12434/engines/v1/"
29-    # Deployment settings when enabled=true
$ grep -n -A1 'replicas\|LLM_BASE' helm/templates/model-runner-deployment.yaml helm/templates/bot-deployment.yaml
helm/templates/model-runner-deployment.yaml:12:    replicas: {{ if .Values.modelRunner.enabled }}1{{ else }}0{{ end }}
helm/templates/model-runner-deployment.yaml-13-    selector:
--
helm/templates/bot-deployment.yaml:13:    replicas: {{ .Values.deployment.defaultReplicas }}
helm/templates/bot-deployment.yaml-14-    selector:
--
helm/templates/bot-deployment.yaml:35:                    - name: LLM_BASE
helm/templates/bot-deployment.yaml-36-                      value: {{ if .Values.modelRunner.enabled }}"http://docker-model-runner/engines/v1/"{{ else }}{{ .Values.modelRunner.hostEndpoint }}{{ end }}
```

`modelRunner.enabled` sets the runner Deployment to one replica or zero and picks the endpoint. The rest of `modelRunner` in `values.yaml`: `image` and `imagePullPolicy`, `gpu` (`enabled`, `vendor` `nvidia` or `amd`, `count`, which become `nvidia.com/gpu` or `amd.com/gpu` resource requests), `resources` (1 CPU and 2Gi by default), `storage.size` (100Gi) and `storageClass`, and `models`, the list to pre-pull, here `ai/smollm2:360M-Q4_K_M`.

## Provider services

Before the `models` element, Compose ran models through a **provider service**, a service whose lifecycle belongs to another program. It still works:

```yaml
services:
  llm:
    provider:
      type: model
      options:
        model: ai/smollm2:360M-Q4_K_M
  app:
    image: alpine
    command: ["sh", "-c", "env | grep -E '^LLM_' | sort; sleep 3600"]
    depends_on: [llm]
```

```console runnable
$ docker compose up -d
 …
 llm Creating
 llm Initializing model runner...
 llm Successfully configured backend for model ai/smollm2:360M-Q4_K_M
 llm Created
 …
$ docker compose logs --no-log-prefix app
LLM_MODEL=ai/smollm2:360M-Q4_K_M
LLM_URL=http://172.17.0.1:12434/engines/v1/
```

(The project also had the `store` service below; its lines cut.) `type: model` makes Compose run the `docker-model` CLI plugin, which pulls and configures the model and tells Compose the variables to give services that `depends_on` it: `LLM_URL` (this time with `/engines/v1/`) and `LLM_MODEL`. `llm` has no container: `docker compose ps` lists only `app`. For models, the docs' advice is the `models` element instead; providers are how Compose reaches anything it does not run itself.

The **`type`** is looked up as, in order (from the docs): "A Docker CLI plugin (e.g., `docker-model`)", "A binary available in the user's PATH", or "A path to the binary or script to execute". A provider is any program that answers Compose's commands, so a shell script can be one. This one logs how it is called and prints messages:

```sh
#!/bin/sh
echo "$(date -u +%T) args: $*" >> /home/learner/lab/prov/calls.log
echo "$(date -u +%T) COMPOSE_PROVIDER_MESSAGES=$COMPOSE_PROVIDER_MESSAGES" >> /home/learner/lab/prov/calls.log
case " $* " in
  *" up "*)
    echo '{"type":"info","message":"creating the bucket"}'
    echo '{"type":"debug","message":"only with --verbose"}'
    echo '{"type":"setenv","message":"URL=http://store.example:9000/lab"}'
    echo '{"type":"rawsetenv","message":"STORE_TOKEN=t0k3n"}'
    ;;
  *" down "*)
    echo '{"type":"info","message":"deleting the bucket"}'
    ;;
esac
```

```yaml
services:
  store:
    provider:
      type: /home/learner/lab/prov/labprov
      options:
        size: 10
        region: lab-1
  llm:
    …
  app:
    image: alpine
    command: ["sh", "-c", "env | grep -E '^(STORE|LLM)_' | sort; sleep 3600"]
    depends_on: [store, llm]
```

```console runnable
$ docker compose up -d
 Network prov_default Creating
 …
 store Creating
 store creating the bucket
 store Created
 …
$ docker compose logs --no-log-prefix app
LLM_MODEL=ai/smollm2:360M-Q4_K_M
LLM_URL=http://172.17.0.1:12434/engines/v1/
STORE_TOKEN=t0k3n
STORE_URL=http://store.example:9000/lab
$ cat calls.log
00:56:59 args: compose metadata
00:56:59 COMPOSE_PROVIDER_MESSAGES=
00:56:59 args: compose --project-name=prov up --size=10 --region=lab-1 store
00:56:59 COMPOSE_PROVIDER_MESSAGES=
$ docker compose down
 …
 store Removing
 store deleting the bucket
 store Removed
 …
$ tail -2 calls.log
00:57:11 args: compose --project-name=prov down --region=lab-1 --size=10 store
00:57:11 COMPOSE_PROVIDER_MESSAGES=
```

That is the protocol, which Compose's extension documentation specifies:

- **`compose metadata`** first: a provider may print JSON describing the options its `up`, `down` and `stop` take. This one printed nothing, which `--verbose` reports as `failed to decode plugin metadata: unexpected end of JSON input`, and Compose carried on.
- **`compose --project-name=prov up --size=10 --region=lab-1 store`**: each option becomes a `--name=value` flag, and the service name comes last. The project name lets a provider tag what it creates, so that `down` finds it.
- **JSON lines on stdout**, each with a `type` and a `message`:
  - `info`: shown as the service's status (`store creating the bucket`).
  - `debug`: shown only with `docker compose --verbose`.
  - `setenv`: a variable for dependent services, prefixed with the service's name: `URL` became `STORE_URL`.
  - `rawsetenv`: a variable passed as it is, `STORE_TOKEN`. The documentation says that if it collides with one the service already has, it wins and Compose logs a warning.
  - `error`: the reason the service failed.
- **`compose … down … store`** on `docker compose down`, with the same options, to release what `up` made.
- **`stop`** is called only for a provider whose metadata declares a `stop` block. This one declares none, so `docker compose stop` called `compose metadata` and nothing else.

"The `compose up` provider command _MUST_ be idempotent" (from the extension documentation): a second `up` must give the same variables for the same resource. The documentation also describes messages this Compose does not have yet, which is why `COMPOSE_PROVIDER_MESSAGES`, the list of message types Compose accepts, is empty here: `get-service-config` to read the service's resolved configuration from stdin, `publish-endpoint` to have Compose run a relay container so dependents reach the resource at `<service>:<port>`, and `get-relay-info` for the address a local endpoint should bind.

Failures, with a provider that reports one and exits 1:

```console runnable
$ cat labprov2
#!/bin/sh
echo '{"type":"info","message":"checking quota"}'
echo '{"type":"error","message":"quota exceeded"}'
exit 1
$ docker compose up -d
 store Creating
 store checking quota
 store quota exceeded
 provider:store quota exceeded
 llm Creating
quota exceeded
$ docker compose ps -a; docker network ls --filter name=prov -q
NAME      IMAGE     COMMAND   SERVICE   CREATED   STATUS    PORTS
9b848f91e474
```

`up` exited with status 1, and no container was created, but the network was: run `docker compose down` after a failed `up`. A provider that prints something that is not JSON fails the same way with `invalid character 't' looking for beginning of object key string`, and a `type` Compose cannot find gives `exec: "nosuchprov": executable file not found in $PATH`.

```quiz
id: model-vars
question: "A service lists `models: [chat-model]`, and `chat-model` is defined as `model: ai/qwen3`. Which variables does the service get?"
options:
  - text: "CHAT_MODEL_URL and CHAT_MODEL_MODEL"
    correct: true
  - text: "CHAT-MODEL_URL and CHAT-MODEL_MODEL"
    why: "Hyphens become underscores; a variable name cannot contain a hyphen."
  - text: "LLM_URL and LLM_MODEL"
    why: "The names come from the model's key in the file, not from a fixed word."
  - text: "QWEN3_URL and QWEN3_MODEL"
    why: "They come from the key, chat-model, not from the model's reference."
explain: "Short syntax: the key upper-cased, hyphens to underscores, then _URL and _MODEL. Long syntax names them yourself with endpoint_var and model_var."
```

```task
id: chat-compose
title: A chat service with its model
goal: |
  In `~/lab/chat`, write a `compose.yaml` and start it:

  - A service `bot` from `alpine:3.22` that runs `sleep infinity`.
  - A model `llm`, `ai/smollm2:360M-Q4_K_M`, with a context of 2048 tokens and the runtime flags `--temp 0`.
  - `bot` gets the model's URL in `LLM_BASE` and its name in `LLM_NAME`.
hints:
  - "The long syntax: under the service, `models:` then `llm:` with `endpoint_var:` and `model_var:`."
  - "`runtime_flags` is a list: `--temp` and `\"0\"` are two items."
  - "`docker compose exec bot env` shows what the service got."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  docker model configure --context-size -1 ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  mkdir -p /home/learner/lab/chat
  cd /home/learner/lab/chat && docker compose down >/dev/null 2>&1
  rm -f /home/learner/lab/chat/compose.yaml
checks:
  - name: bot is running
    run: cd /home/learner/lab/chat && docker compose ps --format '{{.Service}} {{.State}}'
    expect: bot running
  - name: bot has the model's URL and name under the chosen names
    run: cd /home/learner/lab/chat && docker compose exec -T bot sh -c 'echo "$LLM_BASE $LLM_NAME"'
    expect: http://172.17.0.1:12434/v1/ ai/smollm2:360M-Q4_K_M
  - name: Compose configured the model with the context and flags
    run: docker model configure show ai/smollm2:360M-Q4_K_M | jq -r '.[] | select(.Mode == "completion") | "\(.Config["context-size"]) \(.Config["runtime-flags"] // [] | join(" "))"'
    expect: 2048 --temp 0
  - name: bot reaches the model at that URL
    run: cd /home/learner/lab/chat && docker compose exec -T bot sh -c 'wget -qO- -T 10 "${LLM_BASE}models"' | jq -r '.data[].id' | grep -cx 'docker.io/ai/smollm2:360M-Q4_K_M'
    expect: "1"
solution: |
  cd /home/learner/lab/chat
  cat > compose.yaml <<'EOF'
  services:
    bot:
      image: alpine:3.22
      command: ["sleep", "infinity"]
      models:
        llm:
          endpoint_var: LLM_BASE
          model_var: LLM_NAME
  models:
    llm:
      model: ai/smollm2:360M-Q4_K_M
      context_size: 2048
      runtime_flags:
        - "--temp"
        - "0"
  EOF
  docker compose up -d
```

```task
id: script-provider
title: A provider of your own
goal: |
  `~/lab/cache/labcache` is a Compose provider: on `up` it reports a cache's address with a `setenv` message, and it writes every call it gets to `~/lab/cache/calls.log`.

  In `~/lab/cache`, write a `compose.yaml` with a provider service `cache` handled by that script, with the option `size` set to `64`, and a service `web` from `alpine:3.22` running `sleep infinity` that depends on `cache`. Start the project.
hints:
  - "`provider:` with `type:` (the script's path) and `options:`."
  - "`depends_on: [cache]` is what makes Compose give `web` the variable."
  - "`cat ~/lab/cache/labcache` shows which variable it sets; Compose prefixes it with the service's name."
setup: |
  mkdir -p /home/learner/lab/cache
  cd /home/learner/lab/cache && docker compose down >/dev/null 2>&1
  rm -f /home/learner/lab/cache/compose.yaml /home/learner/lab/cache/calls.log
  cat > /home/learner/lab/cache/labcache <<'P'
  #!/bin/sh
  echo "$*" >> /home/learner/lab/cache/calls.log
  case " $* " in
    *" up "*)
      echo '{"type":"info","message":"reserving memory"}'
      echo '{"type":"setenv","message":"URL=redis://cache.example:6379/0"}'
      ;;
    *" down "*)
      echo '{"type":"info","message":"releasing memory"}'
      ;;
  esac
  P
  chmod +x /home/learner/lab/cache/labcache
checks:
  - name: Compose called the provider's up with the option
    run: grep -c -- '--project-name=cache up --size=64 cache' /home/learner/lab/cache/calls.log
    match: '[1-9][0-9]*'
  - name: web got the cache's address
    run: cd /home/learner/lab/cache && docker compose exec -T web sh -c 'echo "$CACHE_URL"'
    expect: redis://cache.example:6379/0
  - name: Only web is a container
    run: cd /home/learner/lab/cache && docker compose ps -a --format '{{.Service}} {{.State}}'
    expect: web running
solution: |
  cd /home/learner/lab/cache
  cat > compose.yaml <<'EOF'
  services:
    cache:
      provider:
        type: /home/learner/lab/cache/labcache
        options:
          size: 64
    web:
      image: alpine:3.22
      command: ["sleep", "infinity"]
      depends_on: [cache]
  EOF
  docker compose up -d
```

```mistakes Common mistakes
- **Writing the runner's address into the app.** It is `172.17.0.1:12434` on Engine and something else on Desktop or in Kubernetes; read the variable Compose sets.
- **One item for a flag and its value.** `"--temp 0"` is one argument, and the runner refuses it: `runtime flag "--temp 0" is not allowed for backend "llama.cpp"`. Use two items.
- **Guessing the short syntax's names.** The model's key, upper-cased, hyphens to underscores, plus `_URL` and `_MODEL`.
- **Expecting `down` to remove models.** It removes containers and networks; models stay in the store until `docker model rm`.
- **Expecting `context_size` in Kubernetes.** Compose Bridge carries the variables and the model list, not the context or the flags.
- **A provider without `depends_on`.** The variables go only to services that depend on the provider service.
- **A provider that prints plain text.** Every stdout line must be a JSON object with `type` and `message`; log to stderr or a file instead.
- **Leaving the network after a failed `up`.** A provider error stops `up` after the network is created; `docker compose down` removes it.
```
