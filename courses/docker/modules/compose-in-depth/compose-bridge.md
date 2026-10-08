---
id: compose-bridge
title: From Compose to Kubernetes with Compose Bridge
summary: "A Compose file already describes services, ports, volumes and networks, which is most of what a Kubernetes deployment needs. Compose Bridge turns the file into Kubernetes manifests or a Helm chart with one command. Learn what it generates and what it maps each part of the file to, where its defaults fall short, and how to change its output with your own templates."
minutes: 16
objectives:
  - Convert a Compose application to Kubernetes manifests with `docker compose bridge convert`
  - Map each part of a Compose file to the Kubernetes object it becomes, and explain what the Kustomize overlay changes
  - Generate a Helm chart instead
  - Customize the output with templates, either from a directory or as your own transformation image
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

```console
$ docker compose bridge convert
Kubernetes resource api-deployment.yaml created
Kubernetes resource web-deployment.yaml created
…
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

The overlay in `out/overlays/desktop` patches the base for Docker Desktop's single-node Kubernetes: it makes the `-published` Services `LoadBalancer`s and adjusts the volume claims. With a cluster at hand you apply one or the other:

```sh
kubectl apply -k out/overlays/desktop    # Docker Desktop
kubectl apply -k out/base                # a cluster where you add your own overlay
```

## Where the defaults fall short

The output is a starting point, not a production deployment. Before you apply it anywhere real, check at least:

- **Replicas.** The default templates take the count from `scale:`; `deploy.replicas` is ignored, so a service with `deploy: {replicas: 3}` becomes a Deployment with 1.
- **Images.** A service with only `build:` becomes image `<project>-<service>`, which no cluster can pull. Build, push to a registry, and set `image:`.
- **Secrets.** A secret's value is written into its Secret manifest, base64-encoded, which is not encryption. Keep the output out of version control, or replace those manifests with your cluster's way of handling secrets. Secrets and configs also need the long form with a `target`; the short form stops the conversion with `invalid value; expected string`.
- **Resources.** `deploy.resources.limits` is not carried over; the Deployments have no limits.
- **Health and order.** A `healthcheck` becomes a liveness probe, which restarts a failing container, but no readiness probe, which keeps traffic away until it is ready. `depends_on` has no equivalent: pods start in any order, so clients must retry their connections.
- **Storage and rollouts.** Every claim asks for 100 Mi with `ReadWriteOnce`, and the rollout strategy is `Recreate`, which stops the old pods before starting new ones.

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

```console
$ docker compose bridge convert -t docker/compose-bridge-helm -o helm
$ find helm -type f | sort
helm/Chart.yaml
helm/templates/0-shop-namespace.yaml
helm/templates/api-deployment.yaml
…
helm/values.yaml
```

`values.yaml` holds what an operator changes per install, such as each service's image, the Service type and default resource limits, and the templates read them as `{{ .Values.api.image }}`.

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

```sh
docker compose bridge transformations create --from docker/compose-bridge-kubernetes transform
```

That writes `transform/Dockerfile` (`FROM docker/compose-bridge-transformer` and `COPY templates /templates`) and `transform/templates/`, with a template per kind of object. Change the templates, then either:

- **use the directory directly** while you work on it: `docker compose bridge convert --templates transform/templates`;
- **build it as an image** to share it: `docker build -t lab/bridge transform`, then `docker compose bridge convert -t lab/bridge`. `docker compose bridge transformations list` shows the transformation images on the machine.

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
  `/root/lab/cid/bridge/compose.yaml` describes project **shop**, whose **api** service has `deploy.replicas: 2`. Generate its Kubernetes manifests into `/root/lab/cid/bridge/k8s`, so that the **api** Deployment asks for **2** replicas. Keep the rest of the file as it is.
hints:
  - "The default templates read `scale`, not `deploy.replicas`."
  - "`docker compose bridge convert -o k8s -y`."
setup: |
  rm -rf /root/lab/cid/bridge && mkdir -p /root/lab/cid/bridge
  cat > /root/lab/cid/bridge/compose.yaml <<'EOF'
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
    run: cd /root/lab/cid/bridge/k8s && ls base/kustomization.yaml base/api-deployment.yaml base/web-deployment.yaml base/api-data-persistentVolumeClaim.yaml overlays/desktop/kustomization.yaml
    expect: |-
      base/api-data-persistentVolumeClaim.yaml
      base/api-deployment.yaml
      base/kustomization.yaml
      base/web-deployment.yaml
      overlays/desktop/kustomization.yaml
  - name: The api Deployment asks for 2 replicas
    run: awk '$1 == "replicas:" {print $2}' /root/lab/cid/bridge/k8s/base/api-deployment.yaml
    expect: "2"
  - name: web is published on 8180
    run: |-
      grep -c 'port: 8180' /root/lab/cid/bridge/k8s/base/web-service.yaml
    expect: "1"
solution: |
  cd /root/lab/cid/bridge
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
  cd /root
```

```task
id: team-labels
title: A transformation of your own
goal: |
  Every service in `/root/lab/cid/teams/compose.yaml` has an `x-team` extension field. Create a transformation in `/root/lab/cid/teams/transform` from `docker/compose-bridge-kubernetes`, and change its Deployment template so each Deployment's own labels, under `metadata`, include `team` with the service's `x-team` value. Build it as the image **lab/team-bridge**, and convert the project with it into `/root/lab/cid/teams/out`.
hints:
  - "`docker compose bridge transformations create --from docker/compose-bridge-kubernetes transform`."
  - "In `transform/templates/base/deployment.tmpl`, the service is `$service`, and `{{ index $service \"x-team\" }}` reads a key with a dash."
  - "`docker build -t lab/team-bridge transform`, then `docker compose bridge convert -t lab/team-bridge -o out -y`."
setup: |
  docker image rm -f lab/team-bridge >/dev/null 2>&1
  rm -rf /root/lab/cid/teams && mkdir -p /root/lab/cid/teams
  cat > /root/lab/cid/teams/compose.yaml <<'EOF'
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
    run: cd /root/lab/cid/teams/out/base && for s in api web; do awk '/^metadata:/{m=1; next} /^spec:/{m=0} m && $1 == "team:" {print FILENAME, $2}' $s-deployment.yaml; done
    expect: |-
      api-deployment.yaml payments
      web-deployment.yaml storefront
  - name: The template, not the output, was changed
    run: grep -c 'x-team' /root/lab/cid/teams/transform/templates/base/deployment.tmpl
    match: '[1-9][0-9]*'
solution: |
  cd /root/lab/cid/teams
  docker compose bridge transformations create --from docker/compose-bridge-kubernetes transform
  sed -i '/^    com.docker.compose.service: {{ \$name }}$/a\    team: {{ index $service "x-team" }}' transform/templates/base/deployment.tmpl
  docker build -t lab/team-bridge transform
  docker compose bridge convert -t lab/team-bridge -o out -y
  cd /root
```

```mistakes Common mistakes
- **Applying the output unread.** It has no readiness probes or limits, 100 Mi claims and `Recreate` rollouts; review it like code someone else wrote.
- **Committing the output with secrets in it.** Secret values are only base64-encoded.
- **Expecting `deploy.replicas` to carry over.** The default templates use `scale`.
- **Services with only `build:`.** Their image names are local; push the images and set `image:` first.
- **Editing the generated files.** The next conversion overwrites them. Change the Compose file, or the templates.
- **Expecting `depends_on` to order pods.** Kubernetes starts them in any order; clients must retry.
```
