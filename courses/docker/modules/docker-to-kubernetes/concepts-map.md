---
id: concepts-map
title: From Docker to Kubernetes concepts
summary: "Kubernetes runs the same OCI images you build with Docker, but it describes everything as objects that controllers keep true. Learn how containers, Compose services, published ports, networks, volumes, environment and secrets map to Pods, Deployments, Services, PersistentVolumeClaims, ConfigMaps and Secrets, which parts of an image Kubernetes reads and which it ignores, and which Docker habits do not carry over."
minutes: 21
objectives:
  - Map containers, Compose services, ports, networks, volumes, configuration and secrets to their Kubernetes objects
  - Explain what a Pod is and why it is not a container
  - Know which parts of an image and a Compose file Kubernetes uses, overrides or ignores
  - Translate docker commands into kubectl commands
  - Generate Services, ConfigMaps, Secrets and Jobs locally, with no cluster
sources:
  - title: "Kubernetes: concepts overview"
    url: https://kubernetes.io/docs/concepts/overview/
  - title: "Kubernetes: Pods"
    url: https://kubernetes.io/docs/concepts/workloads/pods/
  - title: "kubectl for Docker users"
    url: https://kubernetes.io/docs/reference/kubectl/docker-cli-to-kubectl/
resources:
  - title: "Kubernetes: Services"
    url: https://kubernetes.io/docs/concepts/services-networking/service/
    kind: reference
    note: "How a Service selects Pods by label and gives them a stable name and address."
  - title: "Kubernetes: define a command and arguments for a container"
    url: https://kubernetes.io/docs/tasks/inject-data-application/define-command-argument-container/
    kind: reference
    note: "How command and args replace the image's ENTRYPOINT and CMD."
  - title: "Don't panic: Kubernetes and Docker"
    url: https://kubernetes.io/blog/2020/12/02/dont-panic-kubernetes-and-docker/
    kind: article
    note: "Why images built with Docker keep working after Kubernetes stopped talking to the Docker Engine."
---

## The same images, another runtime

Kubernetes runs containers from the same OCI images that `docker build` makes and `docker push` stores. It does not use the Docker Engine to run them: each node's **kubelet** talks to a runtime such as containerd through the Container Runtime Interface, and Kubernetes 1.24 removed the last piece that spoke to dockerd. Nothing about your images has to change; the registry, the tags and the digests are the same.

What changes is the model. With Docker you run commands: `docker run` starts a container now. With Kubernetes you write **objects**, YAML documents that describe what should exist, send them to the API server, and **controllers** keep changing the cluster until it matches. Swarm works the same way, so the swarm modules are a good bridge: a Swarm service and a Kubernetes Deployment are both a desired state that is reconciled for ever.

## The map

```diagram k8s-concepts-map
```

| Docker or Compose | Kubernetes | Notes |
| --- | --- | --- |
| A container | A container in a **Pod** | A Pod is one or more containers that share a network namespace and volumes. |
| `docker run` | A Pod, but almost always a **Deployment** | Pods are not restarted on another node when theirs fails; a Deployment replaces them. |
| A Compose service, a Swarm service | A **Deployment**, plus a **Service** if it is reached | A Deployment keeps `replicas` Pods from a template and rolls updates. |
| `deploy.replicas` | `spec.replicas` | `kubectl scale` changes it. |
| Service names on a user-defined network | The **Service**'s DNS name, `web` or `web.default.svc.cluster.local` | A Service selects Pods by label and gives them one stable address. |
| `ports: "8080:80"` | A Service of type **NodePort** or **LoadBalancer**, or an Ingress or Gateway | Nothing is published unless a Service or `kubectl port-forward` does it. |
| A user-defined network | One flat network for all Pods, restricted by **NetworkPolicy** | Every Pod can reach every other Pod unless a policy says no. |
| A named volume | A **PersistentVolumeClaim**, bound to a PersistentVolume | A StorageClass creates the volume on demand. |
| A bind mount | `hostPath`, for node agents only | The Pod may run on any node, so a host path is rarely what you want. |
| `environment:` and `env_file:` | `env:` and a **ConfigMap** | `envFrom` loads every key of a ConfigMap. |
| Secrets | A **Secret** | Stored base64-encoded, and only encrypted at rest when the cluster is set up to. |
| `configs:` | A ConfigMap mounted as files | |
| `healthcheck:` | **Probes**: startup, readiness and liveness | Kubernetes ignores the image's `HEALTHCHECK`. |
| `restart: always` | The Pod's `restartPolicy: Always` and its controller | |
| `depends_on:` | No equivalent | Use readiness probes, init containers, and apps that retry. |
| `--memory`, `--cpus` | `resources.requests` and `resources.limits` | Requests are what the scheduler reserves; limits are what the kernel enforces. |
| Labels | Labels, used by **selectors** | Services, Deployments and policies find Pods by their labels. |
| A Compose project, a stack | A **namespace** with its manifests, often a Helm chart or Kustomize overlay | |

```quiz
id: pod-not-container
question: "Two containers in one Pod both want to listen on port 8080. What happens?"
options:
  - "Each gets its own IP, so both work"
  - text: "The second fails to bind: containers in a Pod share one network namespace, like containers started with `--network container:`"
    correct: true
  - "Kubernetes remaps the second to another port"
  - "The Pod is split into two Pods"
explain: "Containers in a Pod reach each other on localhost and share the Pod's IP, so their ports must not collide."
```

## Pods

A Pod is the smallest thing Kubernetes schedules: one or more containers that always run together on one node, share an IP address and a hostname, and can share volumes. Most Pods have one container. The others add **sidecars**, helpers such as a log shipper or a proxy that live and die with the app, and **init containers**, which run to completion one after another before the app starts.

Pods are disposable. When a node fails, its Pods are gone and a controller creates new ones, with new names and new IPs, somewhere else. That is why nothing talks to a Pod's IP: clients use a Service, and deployments use a Deployment rather than bare Pods.

## Deployments and Services

```yaml title="web.yaml"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 3
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
    spec:
      containers:
        - name: web
          image: registry.example.com/web@sha256:3f1c9a4b…
          ports:
            - containerPort: 8080
          readinessProbe:
            httpGet:
              path: /health
              port: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector:
    app: web
  ports:
    - port: 80
      targetPort: 8080
```

- The **Deployment** keeps three Pods made from its `template` running. It finds its Pods through `selector`, which must match the template's labels. Changing the template, for example the image, starts a rolling update, like `docker service update --image`.
- The **Service** named `web` gives every Pod with the label `app: web` one stable virtual IP and the DNS name `web`. It forwards its port 80 to the Pods' port 8080, and only to Pods whose readiness probe passes.
- `containerPort` is documentation, like `EXPOSE`: the app listens where it listens, and the Service's `targetPort` is what matters.

## What Kubernetes takes from an image

| Image or Compose setting | In Kubernetes |
| --- | --- |
| `ENTRYPOINT` | Replaced by the container's `command:` |
| `CMD` | Replaced by `args:` |
| `ENV` | Kept; `env:` adds to it and wins |
| `USER` | Kept; `securityContext.runAsUser` replaces it, and `runAsNonRoot: true` refuses a root or non-numeric user it cannot check |
| `WORKDIR` | Kept; `workingDir:` replaces it |
| `EXPOSE` | Ignored |
| `HEALTHCHECK` | Ignored; write probes |
| `STOPSIGNAL` | Used by containerd to stop the container |
| `VOLUME` | containerd gives the path a directory that goes away with the container; declare real volumes in the Pod |

The names are the trap: Kubernetes' `command` is Docker's **entrypoint**, and `args` is Docker's **cmd**. Setting `command:` to what you would pass after the image name in `docker run` drops the image's entrypoint.

A Pod also gets 30 seconds between SIGTERM and SIGKILL by default, `terminationGracePeriodSeconds`, where `docker stop` gives 10.

```quiz
id: command-args
question: "An image has `ENTRYPOINT [\"python\", \"app.py\"]` and `CMD [\"--port\", \"8080\"]`. A Pod sets `command: [\"--port\", \"9090\"]`. What runs?"
options:
  - "`python app.py --port 9090`"
  - "`python app.py --port 8080`"
  - text: "`--port 9090`, which fails: `command` replaces the entrypoint, and the image's CMD is dropped with it"
    correct: true
  - "`--port 9090 --port 8080`"
explain: "To change only the arguments, set `args: [\"--port\", \"9090\"]`."
```

## docker commands and kubectl

| Docker | kubectl |
| --- | --- |
| `docker run -d --name web nginx` | `kubectl create deployment web --image=nginx` |
| `docker ps` | `kubectl get pods` |
| `docker logs -f web` | `kubectl logs -f deploy/web` |
| `docker exec -it web sh` | `kubectl exec -it deploy/web -- sh` |
| `docker inspect web` | `kubectl describe pod web-…` or `kubectl get pod web-… -o yaml` |
| `docker run -p 8080:80 …` | `kubectl port-forward deploy/web 8080:80`, or a Service |
| `docker compose up -d` | `kubectl apply -f .` |
| `docker compose down` | `kubectl delete -f .` |
| `docker service scale web=5` | `kubectl scale deploy/web --replicas=5` |
| `docker service rollback web` | `kubectl rollout undo deploy/web` |
| `docker events` | `kubectl get events --watch` |

### The same map, written out

`kubectl create` runs its generators locally. With `--dry-run=client -o yaml` it prints the object it would have sent and never contacts a cluster, which makes the table above something to check rather than memorise.

A published port is a Service:

```console runnable
$ kubectl create service clusterip web --tcp=80:8080 --dry-run=client -o yaml
apiVersion: v1
kind: Service
metadata:
  labels:
    app: web
  name: web
spec:
  ports:
  - name: 80-8080
    port: 80
    protocol: TCP
    targetPort: 8080
  selector:
    app: web
  type: ClusterIP
status:
  loadBalancer: {}
```

- `port` and `targetPort` are the two halves of `-p 80:8080`, and they keep the same meaning: the port callers use, and the port the container listens on.
- `selector: app: web` is the whole of how a Service finds Pods. It is a label query, not a list — nothing records which Pods belong to it, so Pods can come and go and the Service keeps working.
- `type: ClusterIP` is reachable inside the cluster only, which makes it the equivalent of Compose's `expose:` rather than `ports:`. Publishing outside is `NodePort` or `LoadBalancer`.

`environment:` becomes a ConfigMap:

```console runnable
$ kubectl create configmap web-config --from-literal=GREETING=hello --from-literal=MODE=prod --dry-run=client -o yaml
apiVersion: v1
data:
  GREETING: hello
  MODE: prod
kind: ConfigMap
metadata:
  name: web-config
```

A Docker secret becomes a Secret, and the difference from a ConfigMap is thinner than the name suggests:

```console runnable
$ kubectl create secret generic db-auth --from-literal=password=labpass --dry-run=client -o yaml
apiVersion: v1
data:
  password: bGFicGFzcw==
kind: Secret
metadata:
  name: db-auth
$ echo bGFicGFzcw== | base64 -d
labpass
```

The value is base64, which is an encoding and not encryption — anyone who can read the object can read the password, exactly as with a ConfigMap. What a Secret buys is that it is a separate kind, so access to it can be refused separately, and that it is kept out of logs and `describe` output. Encryption at rest is a cluster setting, not something this object does.

A one-off `docker run` that exits becomes a Job:

```console runnable
$ kubectl create job migrate --image=lab/hello:1 --dry-run=client -o yaml -- /bin/sh -c "echo migrating"
apiVersion: batch/v1
kind: Job
metadata:
  name: migrate
spec:
  template:
    metadata: {}
    spec:
      containers:
      - command:
        - /bin/sh
        - -c
        - echo migrating
        image: lab/hello:1
        name: migrate
        resources: {}
      restartPolicy: Never
status: {}
```

`restartPolicy: Never` is what makes it a task rather than a service: a Deployment's Pods are restarted forever, and this one is allowed to finish. Note where the arguments went — into `command:`, which *replaces* the image's entrypoint rather than adding to it. That is the second mistake in the list below, and the generator will not warn you about it.

### Where the offline trick stops

Two neighbouring commands look like they should work without a cluster and do not:

```console runnable
$ kubectl run web --image=lab/hello:1 --port=8080 --dry-run=client -o yaml
E1008 11:40:09.914478 2575264 memcache.go:265] "Unhandled Error" err="couldn't get current server API group list: Get \"http://localhost:8080/api?timeout=32s\": dial tcp [::1]:8080: connect: connection refused"
The connection to the server localhost:8080 was refused - did you specify the right host or port?
$ kubectl apply -f bad.yaml --dry-run=client
error: error validating "bad.yaml": error validating data: failed to download openapi: Get "http://localhost:8080/openapi/v2?timeout=32s": dial tcp [::1]:8080: connect: connection refused; if you choose to ignore these errors, turn validation off with --validate=false
```

`kubectl run` asks the API server which version of Pod to generate, and `apply --dry-run=client` validates the file against the server's schema. Both need a cluster in spite of the word `client`, and the second says so: validation is the part that needs downloading. `kubectl create <kind> --dry-run=client` is the one that is genuinely local, which is why every example above uses it.

```command
id: kubectl-logs
question: "Follow the logs of the Deployment `api`, like `docker logs -f api`."
accept:
  - kubectl logs -f deploy/api
  - kubectl logs -f deployment/api
  - kubectl logs --follow deploy/api
  - kubectl logs --follow deployment/api
pattern: '^kubectl logs (-f|--follow) (deploy|deployment)/api$'
```

```mistakes
- **Running bare Pods.** Nothing replaces them when their node fails. Use a Deployment.
- **Setting `command:` to change arguments.** It replaces the entrypoint; use `args:`.
- **Relying on the image's `HEALTHCHECK`.** Kubernetes ignores it; write readiness and liveness probes.
- **Expecting `depends_on`.** Pods start in any order; apps must wait for what they need and retry.
- **A selector that does not match the template's labels.** The API rejects the Deployment, and a Service with a wrong selector sends traffic nowhere.
```

## Practice

`kubectl create` can write manifests without a cluster: with `--dry-run=client -o yaml` it prints the object it would have sent. That is enough to practise the map.

```console runnable
$ kubectl create deployment web --image=lab/hello:1 --replicas=3 --port=8080 --dry-run=client -o yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  labels:
    app: web
  name: web
spec:
  replicas: 3
  selector:
    matchLabels:
      app: web
  strategy: {}
  template:
    metadata:
      labels:
        app: web
    spec:
      containers:
      - image: lab/hello:1
        name: hello
        ports:
        - containerPort: 8080
        resources: {}
status: {}
```

- The generator labels everything `app: web` and makes the selector match the template, the part that is easiest to get wrong by hand.
- The container is named after the image, `hello`, not after the Deployment.
- `strategy: {}`, `resources: {}` and `status: {}` are empty placeholders; delete them or fill them in.

```task
id: compose-to-yaml
title: One Compose service as a Deployment and a Service
goal: |
  `~/lab/k8s/map/compose.yaml` describes one service that other services reach as `http://web`, on port 80, while it listens on 8080. Write `~/lab/k8s/map/web.yaml` with what it becomes in Kubernetes, as two documents separated by `---`:

  - a Deployment `web` with 3 replicas of `lab/hello:1`, the variable `GREETING=hello`, and the health check as a **readiness probe** that runs every 10 seconds
  - a Service `web` that sends its port 80 to the Pods' port 8080

  No cluster is needed.
hints:
  - "`kubectl create deployment … --dry-run=client -o yaml` and `kubectl create service clusterip web --tcp=80:8080 --dry-run=client -o yaml` write the skeletons."
  - "The health check fetches `http://localhost:8080/`: a readinessProbe with `httpGet` on path `/` and port 8080, and `periodSeconds: 10`."
setup: |
  mkdir -p /home/learner/lab/k8s/map && cd /home/learner/lab/k8s/map && rm -f web.yaml
  cat > compose.yaml <<'EOF'
  services:
    web:
      image: lab/hello:1
      deploy:
        replicas: 3
      environment:
        GREETING: hello
      expose: ["8080"]
      healthcheck:
        test: ["CMD", "wget", "-qO-", "http://localhost:8080/"]
        interval: 10s
  EOF
checks:
  - name: The Deployment web runs 3 replicas of lab/hello:1
    run: yq 'select(.kind == "Deployment") | .metadata.name + " " + (.spec.replicas | tostring) + " " + .spec.template.spec.containers[0].image' /home/learner/lab/k8s/map/web.yaml
    expect: web 3 lab/hello:1
  - name: Its selector matches its Pods' labels
    run: yq 'select(.kind == "Deployment") | (.spec.selector.matchLabels | length | tostring) + " " + (([.spec.selector.matchLabels | to_entries[] | .key + "=" + .value] - [.spec.template.metadata.labels | to_entries[] | .key + "=" + .value]) | length | tostring)' /home/learner/lab/k8s/map/web.yaml
    match: '^[1-9][0-9]* 0$'
  - name: It sets GREETING=hello
    run: yq 'select(.kind == "Deployment") | .spec.template.spec.containers[0].env[] | select(.name == "GREETING") | .value' /home/learner/lab/k8s/map/web.yaml
    expect: hello
  - name: It has a readiness probe every 10 seconds on port 8080
    run: yq 'select(.kind == "Deployment") | .spec.template.spec.containers[0].readinessProbe | (.periodSeconds | tostring) + " " + (.httpGet.port | tostring)' /home/learner/lab/k8s/map/web.yaml
    expect: 10 8080
  - name: The Service web sends port 80 to 8080 on the Deployment's Pods
    run: yq 'select(.kind == "Service") | .metadata.name + " " + (.spec.type // "ClusterIP") + " " + (.spec.ports[0].port | tostring) + " " + (.spec.ports[0].targetPort | tostring) + " " + .spec.selector.app' /home/learner/lab/k8s/map/web.yaml
    expect: web ClusterIP 80 8080 web
solution: |
  cat > /home/learner/lab/k8s/map/web.yaml <<'EOF'
  apiVersion: apps/v1
  kind: Deployment
  metadata:
    name: web
    labels:
      app: web
  spec:
    replicas: 3
    selector:
      matchLabels:
        app: web
    template:
      metadata:
        labels:
          app: web
      spec:
        containers:
          - name: web
            image: lab/hello:1
            ports:
              - containerPort: 8080
            env:
              - name: GREETING
                value: hello
            readinessProbe:
              httpGet:
                path: /
                port: 8080
              periodSeconds: 10
  ---
  apiVersion: v1
  kind: Service
  metadata:
    name: web
  spec:
    selector:
      app: web
    ports:
      - port: 80
        targetPort: 8080
  EOF
```
