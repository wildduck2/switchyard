---
id: compose-bridge
title: From Compose to Kubernetes with Compose Bridge
summary: "A Compose file already describes services, ports, volumes and networks, which is most of what a Kubernetes deployment needs. Compose Bridge turns the file into Kubernetes manifests or a Helm chart with one command. Learn what it generates and what it maps each part of the file to, where its defaults fall short, and how to change its output with your own templates."
minutes: 26
objectives:
  - Convert a Compose application to Kubernetes manifests with `docker compose bridge convert`
  - Map each part of a Compose file to the Kubernetes object it becomes, and explain what the Kustomize overlay changes
  - Generate a Helm chart instead
  - Customize the output with templates, either from a directory or as your own transformation image
  - Find what the defaults got wrong by reading the output, including the two failures that do not look like failures
sources:
  - title: Compose Bridge
    url: https://docs.docker.com/compose/bridge/
  - title: Use the default Compose Bridge transformation
    url: https://docs.docker.com/compose/bridge/usage/
  - title: Customize Compose Bridge
    url: https://docs.docker.com/compose/bridge/customize/
resources:
  - title: "Kustomize: bases and overlays"
    url: https://github.com/kubernetes-sigs/kustomize/blob/master/site/content/en/docs/Reference/glossary.md
    kind: reference
    note: "The layout Compose Bridge writes: a base, and an overlay that patches it for Docker Desktop."
  - title: "Go text/template"
    url: https://pkg.go.dev/text/template
    kind: reference
    note: "The template language of every Compose Bridge transformation."
---

## One command

`docker compose bridge convert` reads the project in the current directory and writes Kubernetes manifests:

```yaml
name: shop
services:
  web:
    image: nginx:alpine
    ports: ["8080:80"]
  api:
    image: traefik/whoami
    environment:
      LOG_LEVEL: info
    volumes: [data:/data]
volumes:
  data:
```

```console runnable
$ docker compose bridge convert
Kubernetes resource api-deployment.yaml created
Kubernetes resource web-deployment.yaml created
Kubernetes resource api-expose.yaml created
Kubernetes resource web-expose.yaml created
Kubernetes resource 0-shop-namespace.yaml created
Kubernetes resource default-network-policy.yaml created
Kubernetes resource api-data-persistentVolumeClaim.yaml created
Kubernetes resource web-service.yaml created
Kubernetes resource kustomization.yaml created
Kubernetes resource api-data-persistentVolumeClaim.yaml created
Kubernetes resource web-service.yaml created
Kubernetes resource kustomization.yaml created
$ find out -type f | sort
out/base/0-shop-namespace.yaml
out/base/api-data-persistentVolumeClaim.yaml
out/base/api-deployment.yaml
out/base/api-expose.yaml
out/base/default-network-policy.yaml
out/base/kustomization.yaml
out/base/web-deployment.yaml
out/base/web-expose.yaml
out/base/web-service.yaml
out/overlays/desktop/api-data-persistentVolumeClaim.yaml
out/overlays/desktop/kustomization.yaml
out/overlays/desktop/web-service.yaml
```

Twelve lines, and nine files in `out/base` — the last three names appear twice because the overlay writes files of the same name, which is how a Kustomize patch refers to the object it patches.

`-o` picks another output directory, and `-y` overwrites it without asking, which scripts need. The conversion itself runs in a container: a **transformation** image, `docker/compose-bridge-kubernetes` by default, gets the project's model and writes the files. Compose pulls it, and the services' images too, to read the ports they expose.

## What becomes what

```diagram compose-bridge-flow
The fully resolved model goes through a transformation's templates; the output is a Kustomize base and a Docker Desktop overlay.
```

| In the Compose file | In `out/base` |
| --- | --- |
| the project name | a **Namespace**, and the namespace of every object |
| each service | a **Deployment**, with the image, environment, ports and mounts |
| each port a service exposes | a ClusterIP **Service** named after the service (`-expose.yaml`), so other pods reach `api:80` as containers did |
| each published port | a Service named `<service>-published` (`-service.yaml`) on the published port |
| each network | a **NetworkPolicy** that lets pods on the same network talk, and nothing else in |
| each named volume | a **PersistentVolumeClaim** of 100 Mi |
| secrets and configs | a **Secret** per secret, holding its value, and one **ConfigMap** |
| — | `kustomization.yaml` listing all of them |

The API service's Deployment, abridged:

```yaml
kind: Deployment
metadata:
    name: api
    namespace: shop
spec:
    replicas: 1
    strategy:
        type: Recreate
    template:
        spec:
            containers:
                - name: api
                  image: traefik/whoami
                  env:
                    - name: LOG_LEVEL
                      value: "info"
                  volumeMounts:
                    - name: data
                      mountPath: /data
            volumes:
                - name: data
                  persistentVolumeClaim:
                    claimName: api-data
```

The claim and the rollout are worth reading, because both are decisions made for you:

```console runnable
$ grep -E 'storage:|accessModes' -A2 out/base/api-data-persistentVolumeClaim.yaml
    accessModes:
        # TODO would need to check which services use this volume
        - ReadWriteOnce
    volumeMode: Filesystem
--
            storage: 100Mi
$ grep -E 'strategy|type:|replicas' out/base/api-deployment.yaml
    replicas: 1
    strategy:
        type: Recreate
$ grep -c resources out/base/api-deployment.yaml
0
```

The `# TODO` is in the generated file, not something added here: the template knows that `ReadWriteOnce` is wrong for a volume two services share and says so in the output. Take that as the tone of the whole thing — it is a first draft that tells you where it guessed.

The overlay in `out/overlays/desktop` patches the base for Docker Desktop's single-node Kubernetes. A patch holds only what changes, which makes the two files a short list of what Desktop needs:

```console runnable
$ cat out/overlays/desktop/web-service.yaml
# check if there is at least one published port

#! web-service.yaml
# Generated code, do not edit
apiVersion: v1
kind: Service
metadata:
    name: web-published
    namespace: shop
spec:
    type: LoadBalancer
$ cat out/overlays/desktop/api-data-persistentVolumeClaim.yaml
#! api-data-persistentVolumeClaim.yaml
# Generated code, do not edit
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
    name: api-data
    namespace: shop
spec:
    storageClassName: "hostpath" # see docker/desktop-storage-provisioner
$ cat out/overlays/desktop/kustomization.yaml
#! kustomization.yaml
# Generated code, do not edit
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
    - ../../base
patches:
    - path: api-data-persistentVolumeClaim.yaml
    - path: web-service.yaml
```

Two fields: a Service type and a storage class. Everything else comes from `../../base`. The `#!` line at the top of each file is the templates' own output marker, which the last section of this lesson explains — and the stray `# check if there is at least one published port` above it is a template comment that ended up in the file, which is a fair reminder that this output is generated text and not a hand-written manifest.

With a cluster at hand you apply one or the other:

```sh
kubectl apply -k out/overlays/desktop    # Docker Desktop
kubectl apply -k out/base                # a cluster where you add your own overlay
```

## Where the defaults fall short

The output is a starting point, not a production deployment. Before you apply it anywhere real, check at least:

**Replicas.** The default templates take the count from `scale:`; `deploy.replicas` is ignored. The same service written both ways:

```console runnable
$ grep -E 'replicas|resources' out/base/web-deployment.yaml      # from deploy: {replicas: 3}
    replicas: 1
$ grep replicas out/base/web-deployment.yaml                     # from scale: 3
    replicas: 3
```

That first file also had `deploy.resources.limits` set, and `resources` does not appear in the output at all — so **the Deployments have no limits**, whatever the Compose file asked for.

**Images.** A service with only `build:` becomes `<project>-<service>`, which no cluster can pull:

```console runnable
$ grep image: out/base/tool-deployment.yaml
                  image: bld-tool
```

Build it, push it to a registry, and set `image:`.

**Health and order.** A `healthcheck` becomes a liveness probe, which restarts a failing container, and no readiness probe, which is the one that keeps traffic away until a pod is ready:

```console runnable
$ grep -E 'Probe|periodSeconds|failureThreshold' -A2 out/base/web-deployment.yaml
                  livenessProbe:
                    exec:
                        command: ['wget -qO- http://localhost/']
                    periodSeconds: 10
                    failureThreshold: 3
$ grep -c readinessProbe out/base/web-deployment.yaml
0
```

Look at that `command`. The Compose healthcheck was `["CMD", "wget", "-qO-", "http://localhost/"]`, four strings, and the template joined them into one. Kubernetes does not send `exec.command` through a shell, so it will look for a program whose name is the whole string `wget -qO- http://localhost/` and never find it. Any healthcheck with arguments needs fixing by hand, or rewriting as an `httpGet` probe, which is the better answer for an HTTP check anyway.

`depends_on` has no equivalent at all: pods start in any order, so clients must retry their connections.

**Secrets.** A secret's value is written into its Secret manifest, base64-encoded, which is an encoding and not encryption:

```console runnable
$ cat out/base/token-secret.yaml
#! token-secret.yaml
# Generated code, do not edit
apiVersion: v1
kind: Secret
metadata:
    name: token
    namespace: sec
    labels:
        com.docker.compose.project: sec
        com.docker.compose.secret: token
data:
    token: bGFicGFzcwo=
type: Opaque
```

Anyone who can read the file can read the secret. Keep the output out of version control, or replace these manifests with whatever your cluster uses for secrets.

**Configs in short form.** A `configs:` entry written as a bare name, rather than the long form with a `target`, breaks the deployment template — and this is the one to watch, because it does not look like a failure:

```console runnable
$ docker compose bridge convert -y
cannot execute template /templates/base/deployment.tmpl: template: deployment.tmpl:154:40: executing "deployment.tmpl" at <safe>: invalid value; expected string
Kubernetes resource cfg2-configs.yaml created
$ echo $?
0
$ find out -type f | sort
out/base/cfg2-configs.yaml
```

The error is printed, one file is written, the Deployment is not, and the exit status is 0. A script that runs `docker compose bridge convert -y && kubectl apply -k out/base` carries straight on and applies a ConfigMap with nothing to use it. Write configs in the long form:

```yaml
    configs:
      - source: app
        target: /etc/app.conf
```

Then all the files appear, the ConfigMap holds every config as a key, and the container mounts one of them with `subPath`. Secrets do not have this problem — a bare `- token` converts fine and mounts at `/run/secrets/token`, which is where Compose would have put it.

**Storage and rollouts.** Every claim asks for 100 Mi with `ReadWriteOnce`, and the rollout strategy is `Recreate`, which stops the old pods before starting the new ones. Both are in the output above.

```quiz
id: bridge-replicas
question: "A service has `deploy: {replicas: 3}`. You run `docker compose bridge convert` with the default transformation. How many replicas does its Deployment ask for?"
options:
  - text: "1"
    correct: true
  - text: "3"
    why: "The default templates read the service's scale, not deploy.replicas."
  - text: "None: conversion fails because deploy is Swarm-only"
    why: Conversion succeeds; the key is simply not used.
explain: "Use scale: 3 in the Compose file, or change the template."
```

## Helm instead

`-t` picks another transformation. Docker publishes one that writes a Helm chart:

```console runnable
$ docker compose bridge convert -t docker/compose-bridge-helm -o helm -y
$ find helm -type f | sort
helm/Chart.yaml
helm/templates/0-shop-namespace.yaml
helm/templates/api-data-persistentVolumeClaim.yaml
helm/templates/api-deployment.yaml
helm/templates/api-expose.yaml
helm/templates/default-network-policy.yaml
helm/templates/web-deployment.yaml
helm/templates/web-expose.yaml
helm/templates/web-service.yaml
helm/values.yaml
```

The same objects, as templates, plus `values.yaml` — which holds what an operator changes per install:

```console runnable
$ cat helm/values.yaml
#! values.yaml
# Project Name
projectName: shop
# Namespace
namespace: shop
# Default deployment settings
deployment:
    strategy: Recreate
    defaultReplicas: 1
# Default resource limits
resources:
    defaultCpuLimit: "100m"
    defaultMemoryLimit: "512Mi"
# Service settings
service:
    type: LoadBalancer
# Storage settings
storage:
    defaultStorageClass: "hostpath"
    defaultSize: "100Mi"
    defaultAccessMode: "ReadWriteOnce"
# Services variables
api:
    image: traefik/whoami
    imagePullPolicy: IfNotPresent
web:
    image: nginx:alpine
    imagePullPolicy: IfNotPresent

# You can apply the same logic to loop on networks, volumes, secrets and configs...
```

Every default this lesson listed as a shortcoming is a line in that file, which is the real argument for the Helm transformation: the Kubernetes one bakes its guesses into the manifests, and this one puts them where they can be changed. It even gives the resource limits the other transformation leaves out — `100m` and `512Mi`, not from the Compose file but at least present.

The templates read those values the usual way:

```console runnable
$ grep -nE '\.Values' helm/templates/api-deployment.yaml | head -6
7:    namespace: {{ .Values.namespace }}
13:    replicas: {{ .Values.deployment.defaultReplicas }}
19:        type: {{ .Values.deployment.strategy }}
29:                  image: {{ .Values.api.image }}
30:                  imagePullPolicy: {{ .Values.api.imagePullPolicy }}
36:                        cpu: {{ .Values.resources.defaultCpuLimit }}
```

Note the last line of `values.yaml`: the generated chart tells you itself that it stopped at services and did not loop over networks, volumes, secrets and configs. The replicas are still per-chart rather than per-service too, so a chart with two services cannot scale them differently without editing it.

## Your own templates

A transformation is an image with Go templates in `/templates`. Each template runs over the project's model, the same one `docker compose config` prints, extension fields included, and writes one or more files, each starting with a `#! name` line:

```text
{{ $project := .name }}
---
#! 0-{{ $project | safe }}-namespace.yaml
apiVersion: v1
kind: Namespace
metadata:
  name: {{ $project | safe }}
```

Start from the default one rather than from nothing:

```sh runnable
docker compose bridge transformations create --from docker/compose-bridge-kubernetes transform
```

That writes `transform/Dockerfile` (`FROM docker/compose-bridge-transformer` and `COPY templates /templates`) and `transform/templates/`, with a template per kind of object. Change the templates, then either:

- **use the directory directly** while you work on it: `docker compose bridge convert --templates transform/templates`;
- **build it as an image** to share it: `docker build -t lab/bridge transform`, then `docker compose bridge convert -t lab/bridge`. `docker compose bridge transformations list` shows the transformation images on the machine:

```console runnable
$ docker compose bridge transformations list
IMAGE ID            REPO                               TAGS                SIZE
c0bcc41282ad        docker/compose-bridge-helm         latest              7.71MB
8520c84287a5        docker/compose-bridge-kubernetes   latest              7.74MB
```

Under 8 MB each, because a transformation is templates and a tiny binary to run them over the model.

Since templates see extension fields, the file can carry what Kubernetes needs and Compose does not, such as an owning team, and a template turns it into labels or annotations. That is what the extension fields lesson earlier in this module meant by tools reading the model.

```command
id: convert-helm
question: "Convert the project into a Helm chart in the directory `chart`, overwriting it without asking."
accept:
  - docker compose bridge convert -t docker/compose-bridge-helm -o chart -y
  - docker compose bridge convert --transformation docker/compose-bridge-helm --output chart --yes
pattern: '^docker compose bridge convert ((-t |--transformation[ =])docker/compose-bridge-helm ?|(-o |--output[ =])chart ?|(-y|--yes) ?){3}$'
placeholder: docker compose bridge …
```

## Practice

```task
id: bridge-convert
title: Manifests with the right replica count
goal: |
  `~/lab/cid/bridge/compose.yaml` describes project **shop**, whose **api** service has `deploy.replicas: 2`. Generate its Kubernetes manifests into `~/lab/cid/bridge/k8s`, so that the **api** Deployment asks for **2** replicas. Keep the rest of the file as it is.
hints:
  - "The default templates read `scale`, not `deploy.replicas`."
  - "`docker compose bridge convert -o k8s -y`."
setup: |
  rm -rf /home/learner/lab/cid/bridge && mkdir -p /home/learner/lab/cid/bridge
  cat > /home/learner/lab/cid/bridge/compose.yaml <<'EOF'
  name: shop
  services:
    web:
      image: nginx:alpine
      ports: ["8180:80"]
    api:
      image: traefik/whoami
      deploy:
        replicas: 2
      volumes: [data:/data]
  volumes:
    data:
  EOF
checks:
  - name: The manifests are in k8s, with a base and a desktop overlay
    run: cd /home/learner/lab/cid/bridge/k8s && ls base/kustomization.yaml base/api-deployment.yaml base/web-deployment.yaml base/api-data-persistentVolumeClaim.yaml overlays/desktop/kustomization.yaml
    expect: |-
      base/api-data-persistentVolumeClaim.yaml
      base/api-deployment.yaml
      base/kustomization.yaml
      base/web-deployment.yaml
      overlays/desktop/kustomization.yaml
  - name: The api Deployment asks for 2 replicas
    run: awk '$1 == "replicas:" {print $2}' /home/learner/lab/cid/bridge/k8s/base/api-deployment.yaml
    expect: "2"
  - name: web is published on 8180
    run: |-
      grep -c 'port: 8180' /home/learner/lab/cid/bridge/k8s/base/web-service.yaml
    expect: "1"
solution: |
  cd /home/learner/lab/cid/bridge
  cat > compose.yaml <<'EOF'
  name: shop
  services:
    web:
      image: nginx:alpine
      ports: ["8180:80"]
    api:
      image: traefik/whoami
      scale: 2
      volumes: [data:/data]
  volumes:
    data:
  EOF
  docker compose bridge convert -o k8s -y
  cd ~
```

```task
id: team-labels
title: A transformation of your own
goal: |
  Every service in `~/lab/cid/teams/compose.yaml` has an `x-team` extension field. Create a transformation in `~/lab/cid/teams/transform` from `docker/compose-bridge-kubernetes`, and change its Deployment template so each Deployment's own labels, under `metadata`, include `team` with the service's `x-team` value. Build it as the image **lab/team-bridge**, and convert the project with it into `~/lab/cid/teams/out`.
hints:
  - "`docker compose bridge transformations create --from docker/compose-bridge-kubernetes transform`."
  - "In `transform/templates/base/deployment.tmpl`, the service is `$service`, and `{{ index $service \"x-team\" }}` reads a key with a dash."
  - "`docker build -t lab/team-bridge transform`, then `docker compose bridge convert -t lab/team-bridge -o out -y`."
setup: |
  docker image rm -f lab/team-bridge >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/teams && mkdir -p /home/learner/lab/cid/teams
  cat > /home/learner/lab/cid/teams/compose.yaml <<'EOF'
  name: shop
  services:
    web:
      image: nginx:alpine
      ports: ["8080:80"]
      x-team: storefront
    api:
      image: traefik/whoami
      x-team: payments
  EOF
checks:
  - name: lab/team-bridge is a transformation image
    run: docker compose bridge transformations list | awk '{print $2}' | grep -x lab/team-bridge
    expect: lab/team-bridge
  - name: The Deployments carry the team labels
    run: cd /home/learner/lab/cid/teams/out/base && for s in api web; do awk '/^metadata:/{m=1; next} /^spec:/{m=0} m && $1 == "team:" {print FILENAME, $2}' $s-deployment.yaml; done
    expect: |-
      api-deployment.yaml payments
      web-deployment.yaml storefront
  - name: The template, not the output, was changed
    run: grep -c 'x-team' /home/learner/lab/cid/teams/transform/templates/base/deployment.tmpl
    match: '[1-9][0-9]*'
solution: |
  cd /home/learner/lab/cid/teams
  docker compose bridge transformations create --from docker/compose-bridge-kubernetes transform
  sed -i '/^    com.docker.compose.service: {{ \$name }}$/a\    team: {{ index $service "x-team" }}' transform/templates/base/deployment.tmpl
  docker build -t lab/team-bridge transform
  docker compose bridge convert -t lab/team-bridge -o out -y
  cd ~
```

```mistakes Common mistakes
- **Applying the output unread.** It has no readiness probes or limits, 100 Mi claims and `Recreate` rollouts; review it like code someone else wrote.
- **Committing the output with secrets in it.** Secret values are only base64-encoded.
- **Expecting `deploy.replicas` to carry over.** The default templates use `scale`.
- **Services with only `build:`.** Their image names are local; push the images and set `image:` first.
- **Editing the generated files.** The next conversion overwrites them. Change the Compose file, or the templates.
- **Expecting `depends_on` to order pods.** Kubernetes starts them in any order; clients must retry.
- **Trusting the exit status.** A `configs:` entry in short form fails the deployment template, prints the error and still exits 0, leaving a partial `out/base`. Check that the files you expected are there, not just that the command returned.
- **Applying a generated `exec` liveness probe unchanged.** A healthcheck with arguments comes out as one joined string, which is not a program Kubernetes can find. Rewrite it as `httpGet`, or fix the array.
```
