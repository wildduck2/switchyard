---
id: from-compose-to-manifests
title: From a Compose file to manifests
summary: "Compose Bridge gives a first draft of a Compose app's manifests; the rest is judgement. Learn to write the Namespace, Secret, Deployments and Services of a Compose app by hand, turn health checks into probes and depends_on into readiness and retries, generate YAML with kubectl's dry runs instead of typing it, pin every image by digest with Kustomize, and check a change with kubectl diff before applying it."
minutes: 17
objectives:
  - Write a Deployment and Service for each Compose service, and a Namespace, Secret and PersistentVolumeClaim for the rest
  - Turn a Compose health check into readiness and liveness probes, and replace depends_on
  - Generate manifests with kubectl create --dry-run=client -o yaml
  - Pin images with Kustomize and review changes with kubectl diff
sources:
  - title: "Kubernetes: configure liveness, readiness and startup probes"
    url: https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/
  - title: "Kubernetes: declarative management with Kustomize"
    url: https://kubernetes.io/docs/tasks/manage-kubernetes-objects/kustomization/
  - title: "Compose Bridge"
    url: https://docs.docker.com/compose/bridge/
resources:
  - title: "kubectl create"
    url: https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/
    kind: reference
    note: "The generators behind --dry-run=client -o yaml."
  - title: "kubectl diff"
    url: https://kubernetes.io/docs/reference/kubectl/generated/kubectl_diff/
    kind: reference
    note: "What an apply would change, computed by the server."
  - title: "Kompose"
    url: https://kompose.io/
    kind: tool
    note: "An older converter from Compose files to manifests, still maintained."
---

## The app

The same kind of app as in the Compose modules: a web front end, an API and PostgreSQL.

```yaml title="compose.yaml"
name: shop
services:
  web:
    image: registry.example.com/shop-web:1.4.2
    ports: ["8080:80"]
  api:
    image: registry.example.com/shop-api:1.4.2
    environment:
      DATABASE_HOST: db
    secrets: [db-password]
    depends_on:
      db:
        condition: service_healthy
  db:
    image: postgres:18
    environment:
      POSTGRES_PASSWORD_FILE: /run/secrets/db-password
    secrets: [db-password]
    volumes: [data:/var/lib/postgresql]
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "postgres"]
      interval: 5s
      timeout: 3s
      retries: 5
      start_period: 10s
volumes:
  data:
secrets:
  db-password:
    file: ./db-password.txt
```

`docker compose bridge convert`, from the Compose Bridge lesson of [[compose-in-depth]], turns it into a Kustomize base in seconds: a Namespace `shop`, three Deployments, Services, a PersistentVolumeClaim, a Secret and NetworkPolicies. It is a good first draft and nothing more. It has no probes, no resource requests, the `Recreate` strategy everywhere, tags instead of digests, and a 100 Mi volume for a database. The rest of this lesson is the part a converter cannot know.

## Let kubectl write the YAML

Nobody types a Deployment from memory. `kubectl create` has generators, and `--dry-run=client -o yaml` prints the object instead of creating it:

```console runnable
$ kubectl create deployment api --image=registry.example.com/shop-api:1.4.2 --port=8080 \
    --dry-run=client -o yaml > api.yaml
$ kubectl create service clusterip api --tcp=80:8080 --dry-run=client -o yaml >> api.yaml
$ kubectl create secret generic db --from-file=password=db-password.txt \
    --dry-run=client -o yaml > db-secret.yaml
```

The generated files are a skeleton to edit: they have the right shape, the right `apiVersion` and matching labels and selectors. Separate objects in one file with `---`.

## Secrets and configuration

```yaml
env:
  - name: DATABASE_HOST
    value: db
  - name: POSTGRES_PASSWORD_FILE
    value: /run/secrets/db-password
volumeMounts:
  - name: db
    mountPath: /run/secrets/db-password
    subPath: password
    readOnly: true
```

with the volume `secret: {secretName: db}` in the Pod. A Secret can also fill a variable with `valueFrom.secretKeyRef`, but files are safer: variables show up in `/proc`, in crash dumps and in `kubectl describe` of anything that copies them. Keeping the `_FILE` convention means the image runs the same under Compose and Kubernetes.

A Secret manifest holds the value base64-encoded, which is not encryption. It does not belong in Git; teams keep it out with Sealed Secrets, the External Secrets Operator or their cloud's secret store.

## Health checks become probes

Compose has one health check; Kubernetes splits it into three questions:

| Probe | Question | When it fails |
| --- | --- | --- |
| `startupProbe` | Has it finished starting? | The other probes wait; after `failureThreshold` tries the container is restarted |
| `readinessProbe` | Should it get traffic now? | The Pod is taken out of its Services, and nothing is restarted |
| `livenessProbe` | Is it stuck? | The container is restarted |

```diagram probes
```

The database's health check becomes:

```yaml
readinessProbe:
  exec:
    command: ["pg_isready", "-U", "postgres"]
  periodSeconds: 5        # interval
  timeoutSeconds: 3       # timeout
  failureThreshold: 5     # retries
startupProbe:
  exec:
    command: ["pg_isready", "-U", "postgres"]
  periodSeconds: 2
  failureThreshold: 30    # up to a minute, like a generous start_period
```

HTTP services use `httpGet: {path: /health, port: 8080}` instead of `exec`, which costs no process in the container. Be careful with liveness: a probe that fails because a **dependency** is down restarts healthy containers in a loop. Liveness should ask only "is this process working", and readiness "can it serve".

```quiz
id: readiness-vs-liveness
question: "The API's /health returns 503 while the database is unreachable. Which probe should use it?"
options:
  - text: "Readiness: the Pods leave the Service until the database is back, and nothing restarts"
    correct: true
  - "Liveness: restart the API until the database is back"
  - "Startup: the API never finishes starting"
  - "None: Kubernetes cannot check HTTP"
explain: "Restarting the API does not fix the database. A liveness probe on it turns one outage into a crash loop."
```

## depends_on has no equivalent

Pods start in any order and restart independently, so "start `api` after `db` is healthy" cannot be said. Two things replace it:

- The app **retries** its connections, and its readiness probe keeps it out of the Service until it has one. This is the real fix, because the database can also go away later.
- An **init container** blocks the start until a dependency answers, when the app cannot be changed:

```yaml
initContainers:
  - name: wait-for-db
    image: postgres:18
    command: ["sh", "-c", "until pg_isready -h db -U postgres; do sleep 2; done"]
```

## The database

A Deployment with a PersistentVolumeClaim works for one database Pod, with `strategy: Recreate` so an update stops the old Pod, and releases the volume, before the new one starts. The usual shape is a **StatefulSet**: Pods with stable names (`db-0`), each with its own claim from `volumeClaimTemplates`, started and stopped in order. Many teams run databases outside the cluster, as a managed service, and point the app at it with a Service of type `ExternalName` or just a hostname.

## Pinning with Kustomize

`kustomization.yaml` lists the manifests and can change them without editing them. The `images` field replaces a name everywhere it is used, which is how a pipeline pins the digest it built:

```yaml title="kustomization.yaml"
namespace: shop
resources:
  - namespace.yaml
  - db.yaml
  - api.yaml
  - web.yaml
images:
  - name: registry.example.com/shop-api
    digest: sha256:3f1c9a4be2d7…
```

The standalone `kustomize` command writes that entry for you with `kustomize edit set image registry.example.com/shop-api@sha256:3f1c9a4be2d7…`; kubectl has Kustomize built in for everything else:

Three commands use it. On the lab cluster, with a two-resource `kustomization.yaml` of the same shape pinning `localhost:5001/lab/private`, `kubectl kustomize .` prints what would be sent:

```console runnable
$ kubectl kustomize .
apiVersion: v1
kind: Namespace
metadata:
  name: shop
---
apiVersion: apps/v1
kind: Deployment
metadata:
  labels:
    app: api
  name: api
  namespace: shop
spec:
  replicas: 2
  selector:
    matchLabels:
      app: api
  template:
    metadata:
      labels:
        app: api
    spec:
      containers:
      - image: localhost:5001/lab/private@sha256:83041a08a2e66aedc35f1b8900b16b1431f896eca60b5d2ae6ceb90baf5d6f3d
        name: api
        ports:
        - containerPort: 8080
      imagePullSecrets:
      - name: regcred
```

Two changes were made without touching `api.yaml`: `namespace: shop` was added to the Deployment, and the image's tag `:1` became `@sha256:8304…`. The `images` entry matched by **name**, the part before the tag, and **replaced** the reference, so a digest and a tag do not end up side by side.

Then apply it, change `replicas` to 3, and ask what that would do:

```console runnable
$ kubectl apply -k .
namespace/shop created
deployment.apps/api created
$ kubectl diff -k .
--- /tmp/LIVE-3624596595/apps.v1.Deployment.shop.api
+++ /tmp/MERGED-497344357/apps.v1.Deployment.shop.api
@@ -6,7 +6,7 @@
     kubectl.kubernetes.io/last-applied-configuration: |
       {"apiVersion":"apps/v1","kind":"Deployment",…}
   creationTimestamp: "2026-10-06T05:28:33Z"
-  generation: 1
+  generation: 2
   labels:
     app: api
   name: api
@@ -15,7 +15,7 @@
 spec:
   progressDeadlineSeconds: 600
-  replicas: 2
+  replicas: 3
   revisionHistoryLimit: 10
   selector:
     matchLabels:
$ echo $?
1
$ kubectl apply -k .
namespace/shop unchanged
deployment.apps/api configured
$ kubectl diff -k . ; echo "exit $?"
exit 0
```

- `kubectl diff` sends the objects to the API server as a dry run and diffs the result against what runs. It writes both sides to temporary files and diffs those, which is why the header names paths under `/tmp` with random suffixes — they are not yours and they are gone when it returns.
- The difference is shown **defaults included**: `progressDeadlineSeconds: 600` and `revisionHistoryLimit: 10` are in the context lines although no file mentions them, and that is the point of asking the server rather than reading YAML. The same applies to anything a mutating admission webhook would add.
- It diffs more than the fields you set. `generation: 1` → `2` is the server telling you the spec would change at all, and the `last-applied-configuration` annotation carries the whole previous object as one JSON line, abbreviated above as `…`, which is what makes the diff of a large change long.
- **The exit status is the answer**: `1` when something differs, `0` with no output when nothing does. A pipeline can gate on `kubectl diff -k . || echo "drift"` without parsing the text. Note that this reverses the usual meaning, so `set -e` in a script will abort on a difference, which is normally not what you want.
- `kubectl apply` names each object and what happened to it: `created`, `configured` for a change, and `unchanged` for an object that already matched, which is how the second apply reports the Namespace it did not need to touch.

`kubectl apply --dry-run=server` runs every validation and admission check without changing anything. It reports the same verbs with `(server dry run)` after each:

```console runnable
$ kubectl apply -k . --dry-run=server
namespace/shop unchanged (server dry run)
deployment.apps/api configured (server dry run)
$ echo $?
0
```

Unlike `diff` it exits **0** whether or not the objects would change, so it answers "would this be accepted?" and not "would this change anything?". Use `diff` to detect drift and `--dry-run=server` to validate.

```command
id: dry-run-deployment
question: "Print, without creating it, a Deployment named `web` running `nginx:1.29`."
accept:
  - kubectl create deployment web --image=nginx:1.29 --dry-run=client -o yaml
  - kubectl create deployment web --image nginx:1.29 --dry-run=client -o yaml
  - kubectl create deploy web --image=nginx:1.29 --dry-run=client -o yaml
pattern: '^kubectl create (deployment|deploy) web --image[= ]nginx:1\.29 --dry-run=client -o yaml$'
```

```mistakes
- **Shipping Compose Bridge's output as is.** No probes, no requests, tags, and Recreate everywhere.
- **Secrets as plain manifests in Git.** Base64 is not encryption.
- **A liveness probe that checks dependencies.** It restarts healthy Pods when something else fails.
- **Waiting for `depends_on`.** Make the app retry, and gate traffic with readiness.
- **A database Deployment with `RollingUpdate`.** The new Pod waits for a volume the old one holds. Use `Recreate` or a StatefulSet.
```

## Practice

```task
id: shop-manifests
title: A Compose app as a Kustomize app
goal: |
  The button below makes sure the cluster `lab` runs, loads `lab/api:1` and `redis:8-alpine` into it, and writes `~/lab/k8s/shop/compose.yaml`. Write its Kubernetes version in `~/lab/k8s/shop` and apply it with `kubectl apply -k ~/lab/k8s/shop`:

  - `kustomization.yaml` that puts everything in the namespace `shop`, and a Namespace `shop`
  - a Deployment `api` with 2 replicas, `CACHE_HOST=cache`, and its health check as a readiness probe on `/health`, port 8080
  - a Service `api` of type NodePort with node port `30080` to port 8080, which the cluster publishes on the node's port 8081, like `ports: ["8081:8080"]`
  - a Deployment `cache` whose health check becomes a readiness probe that runs `redis-cli ping`, and a Service `cache` on port 6379, so the API reaches it by that name
hints:
  - "Generate skeletons with `kubectl create deployment … --dry-run=client -o yaml` and `kubectl create service nodeport api --tcp=8080:8080 --node-port=30080 --dry-run=client -o yaml`."
  - "`exec: {command: [\"redis-cli\", \"ping\"]}` is a probe that runs a command; `httpGet: {path: /health, port: 8080}` one that fetches a URL."
  - "`kubectl kustomize ~/lab/k8s/shop` prints what `apply -k` would send."
setup: |
  @include shared/cluster.sh
  kubectl delete namespace shop --ignore-not-found >/dev/null 2>&1
  kubectl get svc -A -o json | jq -r '.items[] | select(any(.spec.ports[]?; .nodePort == 30080)) | "\(.metadata.namespace) \(.metadata.name)"' | while read -r ns n; do kubectl -n "$ns" delete svc "$n" >/dev/null; done
  rm -rf /home/learner/lab/k8s/shop && mkdir -p /home/learner/lab/k8s/shop/api && cd /home/learner/lab/k8s/shop
  printf 'FROM busybox:1.37\nRUN mkdir /www && echo api > /www/index.html && echo ok > /www/health\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n' > api/Dockerfile
  docker build -q -t lab/api:1 api >/dev/null && kind load docker-image lab/api:1 --name lab >/dev/null 2>&1
  docker pull -q redis:8-alpine >/dev/null && kind load docker-image redis:8-alpine --name lab >/dev/null 2>&1
  cat > compose.yaml <<'EOF'
  name: shop
  services:
    api:
      image: lab/api:1
      ports: ["8081:8080"]
      deploy:
        replicas: 2
      environment:
        CACHE_HOST: cache
      healthcheck:
        test: ["CMD", "wget", "-qO-", "http://localhost:8080/health"]
        interval: 5s
    cache:
      image: redis:8-alpine
      healthcheck:
        test: ["CMD", "redis-cli", "ping"]
        interval: 5s
  EOF
checks:
  - name: The folder is a Kustomize app
    run: kubectl kustomize /home/learner/lab/k8s/shop >/dev/null && echo builds
    expect: builds
  - name: api has 2 ready replicas and cache 1, in shop
    run: kubectl -n shop get deploy -o jsonpath='{range .items[*]}{.metadata.name}={.status.readyReplicas} {end}'
    expect: api=2 cache=1
    within: 90
  - name: api is ready when /health on 8080 answers
    run: kubectl -n shop get deploy api -o jsonpath='{.spec.template.spec.containers[0].readinessProbe.httpGet.path} {.spec.template.spec.containers[0].readinessProbe.httpGet.port}'
    expect: /health 8080
  - name: api has CACHE_HOST=cache
    run: kubectl -n shop get deploy api -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="CACHE_HOST")].value}'
    expect: cache
  - name: cache is ready when redis-cli ping works
    run: kubectl -n shop get deploy cache -o jsonpath='{.spec.template.spec.containers[0].readinessProbe.exec.command}'
    expect: '["redis-cli","ping"]'
  - name: api reaches cache by name on 6379
    run: kubectl -n shop exec deploy/api -- sh -c 'echo PING | nc -w 2 cache 6379'
    expect: +PONG
    within: 20
  - name: localhost:8081 reaches api through its NodePort
    run: curl -s --max-time 3 localhost:8081/health
    expect: ok
    within: 30
solution: |
  cd /home/learner/lab/k8s/shop
  cat > kustomization.yaml <<'EOF'
  namespace: shop
  resources:
    - namespace.yaml
    - api.yaml
    - cache.yaml
  EOF
  cat > namespace.yaml <<'EOF'
  apiVersion: v1
  kind: Namespace
  metadata:
    name: shop
  EOF
  cat > api.yaml <<'EOF'
  apiVersion: apps/v1
  kind: Deployment
  metadata:
    name: api
  spec:
    replicas: 2
    selector:
      matchLabels:
        app: api
    template:
      metadata:
        labels:
          app: api
      spec:
        containers:
          - name: api
            image: lab/api:1
            ports:
              - containerPort: 8080
            env:
              - name: CACHE_HOST
                value: cache
            readinessProbe:
              httpGet:
                path: /health
                port: 8080
              periodSeconds: 5
  ---
  apiVersion: v1
  kind: Service
  metadata:
    name: api
  spec:
    type: NodePort
    selector:
      app: api
    ports:
      - port: 8080
        targetPort: 8080
        nodePort: 30080
  EOF
  cat > cache.yaml <<'EOF'
  apiVersion: apps/v1
  kind: Deployment
  metadata:
    name: cache
  spec:
    replicas: 1
    selector:
      matchLabels:
        app: cache
    template:
      metadata:
        labels:
          app: cache
      spec:
        containers:
          - name: cache
            image: redis:8-alpine
            ports:
              - containerPort: 6379
            readinessProbe:
              exec:
                command: ["redis-cli", "ping"]
              periodSeconds: 5
  ---
  apiVersion: v1
  kind: Service
  metadata:
    name: cache
  spec:
    selector:
      app: cache
    ports:
      - port: 6379
  EOF
  kubectl apply -k /home/learner/lab/k8s/shop
  kubectl -n shop rollout status deployment/api
  kubectl -n shop rollout status deployment/cache
```
