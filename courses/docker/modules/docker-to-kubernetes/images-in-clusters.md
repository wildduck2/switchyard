---
id: images-in-clusters
title: Images in a cluster
summary: "Every node of a cluster pulls images on its own, with the kubelet deciding when. Learn how imagePullPolicy and its defaults decide whether a node pulls, why a digest is the only reference that means the same image on every node, how imagePullSecrets and service accounts give nodes a private registry's credentials, which images a Pod without credentials may still use from a node's cache, how to get a local build into kind without a registry, and image volumes."
minutes: 26
objectives:
  - Choose an imagePullPolicy and know the default each reference gets
  - Pin images by digest and read which digest a Pod runs
  - Pull from a private registry with a dockerconfigjson Secret and imagePullSecrets, per Pod or per service account
  - Load a locally built image into kind and avoid the pull that ignores it
sources:
  - title: "Kubernetes: images"
    url: https://kubernetes.io/docs/concepts/containers/images/
  - title: "Kubernetes: pull an image from a private registry"
    url: https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/
  - title: "kind: loading an image into your cluster"
    url: https://kind.sigs.k8s.io/docs/user/quick-start/#loading-an-image-into-your-cluster
resources:
  - title: "kind: local registry"
    url: https://kind.sigs.k8s.io/docs/user/local-registry/
    kind: guide
    note: "Running a registry container that the cluster's nodes pull from, with containerd's hosts configuration."
  - title: "Kubernetes: image volumes"
    url: https://kubernetes.io/docs/tasks/configure-pod-container/image-volumes/
    kind: reference
    note: "Mounting an OCI image's files into a Pod, stable since Kubernetes 1.36."
  - title: "Kubernetes: configure service accounts"
    url: https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/#add-imagepullsecrets-to-a-service-account
    kind: reference
    note: "Adding imagePullSecrets to a service account so its Pods get them."
---

## Every node pulls

A Docker host has one image store, and `docker pull` fills it. A cluster has one per node: when a Pod is scheduled on a node, that node's kubelet asks its runtime, usually containerd, to pull the image if it has to. Three nodes running a Deployment means up to three pulls, each with that node's platform and that node's view of the registry.

That is why references matter more in a cluster. A tag is resolved by each node when it pulls, so if `web:1.4` moves between two pulls, two nodes run two different images under one name. A digest is the same image on every node, today and next month.

```yaml
containers:
  - name: web
    image: registry.example.com/web:1.4.2@sha256:3f1c9a4be2d7…
```

With both a tag and a digest, the digest decides and the tag is only there for people to read. The Pod's status records the digest each container actually runs, whatever the spec said:

```console runnable
$ kubectl get pod -l app=private -o jsonpath='{.items[0].status.containerStatuses[0].imageID}'
localhost:5001/lab/private@sha256:4acc9eebab5d484bb5443dc6d98effbe0d523f154a4239b50b79fe9b3a358b2c
```

`-l app=private` selects Pods by label, `.items[0]` takes the first, and `containerStatuses` has one entry per container, in the Pod's order. For an image copied in with `kind load`, the ID reads `docker.io/library/import-…@sha256:…`: the import has no registry digest to report.

## When a node pulls

`imagePullPolicy` decides, each time a container starts:

| Policy | The kubelet |
| --- | --- |
| `IfNotPresent` | pulls only when the node does not have the image |
| `Always` | asks the registry what the reference points to, and pulls only if that digest is not on the node |
| `Never` | never pulls; the container fails to start if the image is not there |

```diagram pull-policy
```

If you leave it out, Kubernetes picks one when the Pod is created:

- `Always` for a tag of `:latest` or no tag at all
- `IfNotPresent` for any other tag, and for a digest

`Always` is cheaper than it sounds: it resolves the tag with one request and downloads nothing when the digest has not changed. It is what makes a moving tag update on restart, and why a Pod on `:latest` cannot start when the registry is down, even with the image on the node.

```quiz
id: default-policy
question: "A Pod uses `image: web:dev` and sets no pull policy. What does its node do when the container starts?"
options:
  - text: "Pulls `web:dev` only if the node does not already have it: any tag other than `latest` gets `IfNotPresent`"
    correct: true
  - "Always contacts the registry"
  - "Never pulls"
  - "Pulls it every time"
explain: "`latest` or no tag gets `Always`; every other tag and every digest gets `IfNotPresent`."
```

## Private registries

Without credentials, a private image fails like this:

```console runnable
$ kubectl create deployment private --image=localhost:5001/lab/private@sha256:4acc9eebab5d484bb5443dc6d98effbe0d523f154a4239b50b79fe9b3a358b2c
$ kubectl get pods -l app=private
NAME                      READY   STATUS         RESTARTS   AGE
private-9c679dc89-dqmjd   0/1     ErrImagePull   0          8s
$ kubectl get events --field-selector involvedObject.kind=Pod
LAST SEEN   TYPE      REASON      OBJECT                         MESSAGE
12s         Warning   Failed      pod/private-5fd756c645-z4bcn   Failed to pull image "localhost:5001/lab/private@sha256:4acc…": failed to pull and unpack image "localhost:5001/lab/private@sha256:4acc…": failed to resolve reference "localhost:5001/lab/private@sha256:4acc…": pull access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials
11s         Normal    BackOff     pod/private-5fd756c645-z4bcn   Back-off pulling image "localhost:5001/lab/private@sha256:4acc…"
```

(The digest is written in full three times in the real message; `4acc…` stands for it here.) **ErrImagePull** is a failed attempt; the kubelet then waits longer and longer between attempts, up to five minutes, and shows **ImagePullBackOff** while it waits.

That message is three errors nested in one, and it is worth reading **from the inside out**, because the innermost one is the cause:

1. `pull access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials` — containerd's own words. The node had nothing to log in with. Note what it does **not** know: a registry answers `401` the same way whether the repository is private or absent, which is why one message offers both.
2. `failed to resolve reference` — the step that failed was resolving the reference to a manifest, before any layer was fetched. A failure further in would say `unpack` or name a layer's digest.
3. `failed to pull and unpack image` — the whole operation the kubelet asked for.

The `TYPE` column separates them too: the pull failure is a `Warning`, while `BackOff` is `Normal`, because waiting before a retry is the kubelet working as designed rather than a second fault.

A node pulls with the credentials the Pod gives it. They live in a Secret of type `kubernetes.io/dockerconfigjson`, which holds the same JSON as `~/.docker/config.json`:

```console runnable
$ kubectl create secret docker-registry regcred \
    --docker-server=localhost:5001 \
    --docker-username=lab --docker-password=lab-pass
secret/regcred created
$ kubectl get secret regcred -o jsonpath='{.type}'
kubernetes.io/dockerconfigjson
$ kubectl get secret regcred -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d
{"auths":{"localhost:5001":{"username":"lab","password":"lab-pass","auth":"bGFiOmxhYi1wYXNz"}}}
```

`--docker-server` must be the registry exactly as it appears in the image reference, port included, because the kubelet picks credentials by matching that host. The key `.dockerconfigjson` has a dot, which jsonpath needs escaped as `\.`. The decoded value is plain: anyone who can read Secrets in the namespace can read the password, so Secrets are protected by who may read them, not by the encoding.

Then a Pod names it:

```yaml
spec:
  imagePullSecrets:
    - name: regcred
  containers:
    - name: web
      image: registry.example.com/web@sha256:3f1c9a4be2d7…
```

Or every Pod of a service account gets it, which is how a namespace is usually set up:

```console runnable
$ kubectl patch serviceaccount default -p '{"imagePullSecrets": [{"name": "regcred"}]}'
serviceaccount/default patched
```

That is a **strategic merge patch**, the default, so the one key given replaces `imagePullSecrets` and leaves the rest of the service account alone. It is not additive: patching a second time with a different name replaces the list rather than appending to it, and to take the secrets off again you need a JSON patch that removes the key, `kubectl patch serviceaccount default --type=json -p '[{"op":"remove","path":"/imagePullSecrets"}]'`. Pods already running keep what they were created with; only new Pods pick the change up.

- The Secret must be in the Pod's namespace.
- `--from-file=.dockerconfigjson=$HOME/.docker/config.json` copies a config file into a Secret, but only credentials written **in** the file: with a `credsStore` such as Docker Desktop's, the file holds no passwords and the Secret is useless.
- Managed clusters pull from their cloud's registry through **kubelet credential providers**, which fetch short-lived tokens for the node, so Pods need no Secret at all.

A private image already on a node used to be usable by any Pod scheduled there, with or without credentials. Since Kubernetes 1.35, the kubelet checks by default that a Pod asking for an image pulled with credentials has those credentials too; the kubelet's `imagePullCredentialsVerificationPolicy` sets how strict it is.

```quiz
id: pull-secret-namespace
question: "`regcred` exists in the namespace `default`. A Pod in the namespace `shop` names it in `imagePullSecrets`, and its image is private. What happens?"
options:
  - "It pulls with regcred"
  - text: "The pull fails with `ErrImagePull`: Secrets are only visible in their own namespace"
    correct: true
  - "Kubernetes copies regcred into `shop`"
  - "It pulls anonymously and succeeds"
explain: "Create the Secret in every namespace that needs it, or have a tool copy it."
```

## Local images and kind

A cluster made with kind runs its nodes as containers, each with its own containerd. The images in your Docker Engine are not in them. `kind load docker-image` copies one in:

```console runnable
$ docker build -t lab/hello:1 .
$ kind load docker-image lab/hello:1 --name lab
Image: "lab/hello:1" with ID "sha256:809278378d6d9167d61330866c46d3bf19b36f7e2ed872cfe3a02f64ac34eb00" not yet present on node "lab-control-plane", loading...
```

The trap is the pull policy. `lab/hello:1` gets `IfNotPresent`, finds the image and starts. An image without a tag gets `Always`, and the kubelet goes to Docker Hub although the image is right there:

```console runnable
$ kind load docker-image lab/web:latest --name lab
Image: "lab/web:latest" with ID "sha256:3cbc2437ffe1affb007e369f2c05bc7cf05b647deaa74fdec77faed879e40bd4" not yet present on node "lab-control-plane", loading...
$ kubectl create deployment latest --image=lab/web
$ kubectl get deploy latest -o jsonpath='{.spec.template.spec.containers[0].imagePullPolicy}'
Always
$ kubectl get pods -l app=latest
NAME                      READY   STATUS         RESTARTS   AGE
latest-6648c4d48c-jhglr   0/1     ErrImagePull   0          13s
$ kubectl get events --field-selector involvedObject.kind=Pod
…  Failed to pull image "lab/web": … failed to resolve reference "docker.io/lab/web:latest": docker.io/lab/web:latest: not found
```

`lab/web` means `docker.io/lab/web:latest`, the same rule as in Docker, and nobody pushed that to Docker Hub. Tag local builds with anything but `latest`, or set `imagePullPolicy: IfNotPresent` in the container.

The alternative is a registry. kind's local registry guide runs a `registry` container on the `kind` network, where the nodes can reach it by its name, publishes it on the host's `localhost:5001` for `docker push`, and gives each node's containerd a `hosts.toml` so that images named `localhost:5001/…` are fetched from the container:

```toml title="/etc/containerd/certs.d/localhost:5001/hosts.toml, in the node"
[host."http://kind-registry:5000"]
```

Inside a node, `localhost` is the node itself, where no registry listens. The file makes one name work in both places: `docker push localhost:5001/lab/private:1` on the host, and `image: localhost:5001/lab/private@sha256:…` in a Pod. containerd sends the Pod's credentials for `localhost:5001` to the host it maps to.

```command
id: kind-load
question: "Copy the image `api:1` from Docker into the kind cluster named `dev`."
accept:
  - kind load docker-image api:1 --name dev
  - kind load docker-image --name dev api:1
  - kind load docker-image api:1 -n dev
  - kind load docker-image -n dev api:1
pattern: '^kind load docker-image (api:1 (--name|-n) dev|(--name|-n) dev api:1)$'
```

## Image volumes

Kubernetes 1.36 made **image volumes** stable: a volume whose content is an OCI image, mounted read-only into a container, like Docker's `--mount type=image`. Models, static assets or plugins can then ship as their own image, pinned and pulled like any other, and change on their own schedule.

```yaml title="site.yaml"
apiVersion: v1
kind: Pod
metadata:
  name: site
spec:
  containers:
    - name: web
      image: busybox:1.37
      command: ["sh", "-c", "ls /site/www && cat /site/www/index.html && sleep 3600"]
      volumeMounts:
        - name: site
          mountPath: /site
  volumes:
    - name: site
      image:
        reference: localhost:5001/lab/private:1
        pullPolicy: IfNotPresent
  imagePullSecrets:
    - name: regcred
```

```console runnable
$ kubectl apply -f site.yaml
pod/site created
$ kubectl logs site
index.html
a private image
$ kubectl exec site -- touch /site/x
touch: /site/x: Read-only file system
command terminated with exit code 1
```

- `reference` is pulled like a container's image, with the same `pullPolicy` choices and the Pod's `imagePullSecrets`.
- The whole filesystem of the image appears under `mountPath`: the image put its file in `/www`, so it is at `/site/www`.
- The mount is always read-only, and the image's `ENTRYPOINT` and `CMD` are ignored: only its files are used.

## Platforms

Each node pulls the platform it runs, and says which that is:

```console runnable
$ kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.architecture}'
arm64
$ kubectl get nodes -o jsonpath='{.items[0].metadata.labels.kubernetes\.io/arch}'
arm64
```

A multi-platform index serves a mixed cluster from one reference. Push one with both platforms and the Pod runs, and what it records is the **index's** digest, not the manifest it selected:

```console runnable
$ docker buildx build --platform linux/amd64,linux/arm64 --push -t localhost:5001/lab/both:1 .
$ kubectl get pod -l app=both -o jsonpath='{.items[0].status.containerStatuses[0].imageID}'
localhost:5001/lab/both@sha256:1fb7d29f5e83326476036098a7449556d33b20abd6630594eaa46143de270b99
```

```text
index    sha256:1fb7d29f5e83326476036098a7449556d33b20abd6630594eaa46143de270b99
amd64    sha256:d0a6c29e08df8d4aa932a2b99d434a7d86b81103f45cec9bf0af266724bf1661
arm64    sha256:3ba02892531e3d9f65726d718f5045e7d5bff32f5b49001e6b0429cddfcbc13c
```

So pinning an index's digest in a manifest is still one reference for a mixed cluster: every node resolves it to its own entry, and `imageID` on each of them reads back the index you pinned.

### No matching entry is a pull failure, not a scheduling failure

Push an index that has amd64 and s390x and nothing for this node:

```console runnable
$ docker buildx build --platform linux/amd64,linux/s390x --push -t localhost:5001/lab/noarm:1 .
$ kubectl get pod noarm
NAME    READY   STATUS         RESTARTS   AGE
noarm   0/1     ErrImagePull   0          1s
$ kubectl describe pod noarm | sed -n '/Events:/,$p'
Events:
  Type     Reason     Age   From               Message
  ----     ------     ----  ----               -------
  Normal   Scheduled  2s    default-scheduler  Successfully assigned default/noarm to lab-control-plane
  Normal   Pulling    1s    kubelet            Pulling image "localhost:5001/lab/noarm:1"
  Warning  Failed     1s    kubelet            Failed to pull image "localhost:5001/lab/noarm:1": rpc error: …
  Warning  Failed     1s    kubelet            Error: ErrImagePull
```

The Pod was **scheduled first**. The scheduler does not look inside images, so a node that cannot possibly run this one still gets it, and the failure arrives as an `ErrImagePull` from the kubelet rather than as a `Pending` Pod. The reason is only readable in full from the container's status:

```console runnable
$ kubectl get pod noarm -o jsonpath='{.status.containerStatuses[0].state.waiting.message}'
rpc error: code = NotFound desc = failed to pull and unpack image "localhost:5001/lab/noarm:1": no match for platform in manifest: not found
```

`code = NotFound` is containerd's answer, and `no match for platform in manifest` is the part that matters. Docker says the same thing about the same index in its own words, which name the platform it wanted:

```console runnable
$ docker pull localhost:5001/lab/noarm:1
Error response from daemon: no matching manifest for linux/arm64/v8 in the manifest list entries: no match for platform in manifest: not found
```

### A wrong-platform image that runs anyway

The claim that a single-platform image fails elsewhere with `exec format error` has a condition on it worth knowing. Build an amd64-only image, copy it past the registry with `kind load`, and run it on the arm64 node:

```console runnable
$ docker image inspect lab/amd64only:1 -f '{{.Os}}/{{.Architecture}}'
linux/amd64
$ kind load docker-image lab/amd64only:1 --name lab
$ kubectl get pods -l app=wrongarch
NAME                         READY   STATUS    RESTARTS   AGE
wrongarch-55c598d898-qp6qm   1/1     Running   0          43s
$ kubectl logs -l app=wrongarch
running
$ kubectl get events --field-selector involvedObject.kind=Pod | grep Pulled
42s   Normal   Pulled   pod/wrongarch-…   Container image "lab/amd64only:1" already present on machine and can be accessed by the pod
```

Running, with nothing in the events to suggest anything unusual. The kernel is why:

```console runnable
$ docker exec lab-control-plane ls /proc/sys/fs/binfmt_misc
arm  i386  mips64  mips64le  ppc64le  register  riscv64  s390x  status  x86_64
$ docker exec lab-control-plane cat /proc/sys/fs/binfmt_misc/x86_64
enabled
interpreter /usr/bin/qemu-x86_64
flags: POCF
offset 0
magic 7f454c4602010100000000000000000002003e00
mask fffffffffffefe00fffffffffffffffffeffffff
```

`binfmt_misc` is **one table per kernel**: a registration says "a file whose header matches this magic is executed by that interpreter". Docker Desktop registers qemu for the platforms it can emulate, so every container on that kernel inherits the arrangement, inside a kind node as much as outside it. The entry list is also the answer to a question you may have had about building multi-platform images without a builder per architecture.

What the emulation costs is the part Kubernetes will not tell you. The same counting loop, built twice:

```console runnable
$ docker run --rm lab/native:1     # linux/arm64
0.8s
$ docker run --rm lab/foreign:1    # linux/amd64
7.9s
```

Ten times slower, silently. So the failure mode is not what the single sentence suggests. On a developer's machine the wrong-platform Pod starts, passes its tests slowly, and looks fine; on a production node with no qemu registered the same Pod dies with `exec format error` in its logs and `CrashLoopBackOff` in its status. `docker run` at least warns - `WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8)` - and nothing in the Pod's events or status says it at all.

### Keeping a Pod on nodes that fit

```yaml
spec:
  nodeSelector:
    kubernetes.io/arch: amd64
```

```console runnable
$ kubectl get pod amd64pod
NAME       READY   STATUS    RESTARTS   AGE
amd64pod   0/1     Pending   0          6s
$ kubectl get events --field-selector involvedObject.name=amd64pod
LAST SEEN   TYPE      REASON             OBJECT         MESSAGE
6s          Warning   FailedScheduling   pod/amd64pod   0/1 nodes are available: 1 node(s) didn't match Pod's node affinity/selector.
```

This is the failure you want: `Pending` with a scheduler message naming the selector, rather than a container that starts and misbehaves. Build and push an index with every node's platform where you can; where you cannot, say so in the spec and let the scheduler refuse.

```mistakes
- **Tags in manifests.** Nodes resolve them separately; pin digests.
- **`latest` for images loaded into kind.** It gets `Always` and tries a registry. Use another tag.
- **A Secret in the wrong namespace.** imagePullSecrets only see their own namespace.
- **A dockerconfigjson made from a file that uses a credential store.** It has no passwords in it.
- **One platform for a mixed cluster.** Push an index with every node's platform.
- **Expecting a platform mismatch to be loud.** With qemu registered in the kernel, which is the normal state on a developer's machine, the Pod runs about ten times slower and reports nothing. The `exec format error` happens on the server that has no handler.
- **Reading a missing platform as a scheduling problem.** The Pod is scheduled first; the failure is `ErrImagePull`, and `no match for platform in manifest` is only in the container status's `waiting.message`.
- **Pinning a per-architecture digest for a mixed cluster.** Pin the index's digest: each node resolves its own entry, and `imageID` reads back the index.
```

## Practice

```task
id: private-by-digest
title: A private image, by digest
goal: "The button below makes sure the cluster `lab` runs, starts kind's local registry as `kind-registry` with the user `lab` and the password `lab-pass`, published on `localhost:5001` and mapped in the node's containerd as above, and pushes `localhost:5001/lab/private:1`. Create the Secret `regcred` for that registry, and a Deployment named `private` that runs the image **by its digest** and pulls it with `regcred`."
hints:
  - "After `docker login localhost:5001`, `docker buildx imagetools inspect localhost:5001/lab/private:1` shows the digest."
  - "`kubectl create secret docker-registry` takes `--docker-server`, `--docker-username` and `--docker-password`."
  - "`kubectl create deployment` has no flag for pull secrets: add `imagePullSecrets` with `kubectl patch`, `kubectl edit`, or write the manifest."
setup: |
  @include shared/cluster.sh
  @include shared/registry.sh
  kubectl delete deploy private --ignore-not-found >/dev/null 2>&1
  kubectl delete secret regcred --ignore-not-found >/dev/null 2>&1
  docker logout localhost:5001 >/dev/null 2>&1
checks:
  - name: regcred holds credentials for localhost:5001
    run: echo "$(kubectl get secret regcred -o jsonpath='{.type}') $(kubectl get secret regcred -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d | jq -r '.auths | keys | join(",")')"
    expect: kubernetes.io/dockerconfigjson localhost:5001
  - name: private pulls with regcred
    run: kubectl get deploy private -o jsonpath='{.spec.template.spec.imagePullSecrets[*].name}'
    expect: regcred
  - name: private names the image by the registry's digest
    run: 'd=$(curl -sI -u lab:lab-pass -H "Accept: application/vnd.oci.image.index.v1+json" -H "Accept: application/vnd.oci.image.manifest.v1+json" localhost:5001/v2/lab/private/manifests/1 | tr -d "\r" | awk "tolower(\$1)==\"docker-content-digest:\"{print \$2}") && [ -n "$d" ] && [ "$(kubectl get deploy private -o jsonpath="{.spec.template.spec.containers[0].image}")" = "localhost:5001/lab/private@$d" ] && echo pinned'
    expect: pinned
  - name: Its Pod runs
    run: kubectl get deploy private -o jsonpath='{.status.readyReplicas}'
    expect: "1"
    within: 60
solution: |
  echo lab-pass | docker login -u lab --password-stdin localhost:5001
  d=$(docker buildx imagetools inspect localhost:5001/lab/private:1 --format '{{json .Manifest}}' | jq -r .digest)
  kubectl create secret docker-registry regcred --docker-server=localhost:5001 --docker-username=lab --docker-password=lab-pass
  kubectl create deployment private --image=localhost:5001/lab/private@$d
  kubectl patch deployment private -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"regcred"}]}}}}'
  kubectl rollout status deployment/private
```

```task
id: loaded-latest
title: A loaded image that will not start
goal: "The button below builds `lab/web:latest`, loads it into the cluster `lab` with `kind load docker-image`, and creates the Deployment `web` with `--image=lab/web`. Its Pod fails with `ErrImagePull`. Make it run the image that is already on the node, **without** changing the image reference and without pushing anything."
hints:
  - "`kubectl get deploy web -o jsonpath='{.spec.template.spec.containers[0].imagePullPolicy}'`"
  - "`kubectl create deployment` names the container after the image, so it is `web`."
setup: |
  @include shared/cluster.sh
  kubectl delete deploy web --ignore-not-found >/dev/null 2>&1
  mkdir -p /home/learner/lab/k8s/web && cd /home/learner/lab/k8s/web
  printf 'FROM busybox:1.37\nRUN mkdir /www && echo "loaded, not pulled" > /www/index.html\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n' > Dockerfile
  docker build -q -t lab/web:latest . >/dev/null
  kind load docker-image lab/web:latest --name lab >/dev/null 2>&1
  kubectl create deployment web --image=lab/web --port=8080 >/dev/null
checks:
  - name: web still names lab/web, with a policy that uses the node's copy
    run: kubectl get deploy web -o jsonpath='{.spec.template.spec.containers[0].image} {.spec.template.spec.containers[0].imagePullPolicy}'
    match: '^lab/web (IfNotPresent|Never)$'
  - name: Its Pod runs
    run: kubectl get deploy web -o jsonpath='{.status.readyReplicas}'
    expect: "1"
    within: 60
  - name: It serves the loaded image
    run: kubectl exec deploy/web -- wget -qO- localhost:8080
    expect: loaded, not pulled
    within: 20
solution: |
  kubectl patch deployment web -p '{"spec":{"template":{"spec":{"containers":[{"name":"web","imagePullPolicy":"IfNotPresent"}]}}}}'
  kubectl rollout status deployment/web
```
