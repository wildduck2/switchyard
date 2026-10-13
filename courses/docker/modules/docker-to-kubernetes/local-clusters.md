---
id: local-clusters
title: A local cluster with kind
summary: "kind runs a whole Kubernetes cluster as Docker containers, one per node. Create a cluster, read everything it made: the node container, the kubeconfig context, the control plane Pods and the containers the node's containerd runs; publish a NodePort to the host with a config file, add worker nodes, copy a local image into the cluster, and know what Docker Desktop's own Kubernetes, with its kubeadm and kind provisioners, does differently."
minutes: 23
objectives:
  - Create, list and delete kind clusters, and read the node container, the context and the Pods that kind creates
  - Write a kind configuration with port mappings and worker nodes
  - Get a locally built image into a cluster and reach a Deployment through a NodePort
  - Compare kind with Docker Desktop's Kubernetes and its two provisioners
sources:
  - title: "kind: quick start"
    url: https://kind.sigs.k8s.io/docs/user/quick-start/
  - title: "kind: configuration"
    url: https://kind.sigs.k8s.io/docs/user/configuration/
  - title: "Docker Desktop: Kubernetes"
    url: https://docs.docker.com/desktop/use-desktop/kubernetes/
resources:
  - title: "kind releases"
    url: https://github.com/kubernetes-sigs/kind/releases
    kind: reference
    note: "Each release lists the node images built for it, by digest."
  - title: "Kubernetes: organizing cluster access using kubeconfig files"
    url: https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/
    kind: reference
    note: "Clusters, users and contexts in ~/.kube/config."
  - title: "minikube"
    url: https://minikube.sigs.k8s.io/docs/start/
    kind: tool
    note: "Another local cluster, in a VM or in a Docker container."
  - title: "k3d"
    url: https://k3d.io/
    kind: tool
    note: "Runs k3s, a small Kubernetes distribution, in Docker containers."
---

## A cluster made of containers

A Kubernetes cluster is a set of **nodes**, machines that each run a kubelet and a container runtime, and a **control plane**: the API server, etcd, the scheduler and the controller manager. **kind**, Kubernetes IN Docker, makes each node a Docker container. The container runs a small Linux system of its own, with systemd, containerd and the kubelet, so it behaves like a machine; the control plane runs inside it as Pods.

```diagram kind-node
```

The Kubernetes project uses kind to test Kubernetes itself, which is why it starts quickly and needs nothing but Docker. The sandbox has kind 0.33.0, whose default node image runs Kubernetes 1.37.0, and kubectl 1.36.

| Tool | What a node is | Good for |
| --- | --- | --- |
| **kind** | a Docker container from `kindest/node` | fast, disposable clusters, several nodes, CI |
| **Docker Desktop's Kubernetes** | Desktop's containers, made with kubeadm or kind | a cluster that is already there on a laptop |
| **minikube** | a VM, or a Docker container | add-ons such as an ingress controller with one command |
| **k3d** | a Docker container running k3s | a lighter distribution, quick to start |

## Creating a cluster

```console runnable
$ kind create cluster --name dev
Creating cluster "dev" ...
 ✓ Ensuring node image (kindest/node:v1.37.0) 🖼️
 ✓ Preparing nodes 📦
 ✓ Writing configuration 📜
 ✓ Starting control-plane 🕹️
 ✓ Installing CNI 🔌
 ✓ Installing StorageClass 💾
Set kubectl context to "kind-dev"
You can now use your cluster with:

kubectl cluster-info --context kind-dev

Thanks for using kind! 😊
```

Each line is one step:

1. **Ensuring node image** pulls `kindest/node:v1.37.0` if Docker does not have it: 355 MB to download and 1.3 GB on disk. The first cluster takes minutes for this; later ones start in about a minute.
2. **Preparing nodes** creates the container `dev-control-plane` and starts systemd in it.
3. **Writing configuration** writes kubeadm's configuration into the node.
4. **Starting control-plane** runs `kubeadm init` inside the node: certificates, then the API server, etcd, the scheduler and the controller manager as Pods.
5. **Installing CNI** installs **kindnet**, the network plugin that gives Pods their addresses.
6. **Installing StorageClass** installs the **local-path provisioner**, so a PersistentVolumeClaim gets a directory on the node.

Without `--name`, the cluster is called `kind`. `--wait 90s` makes the command return only once the control plane node is Ready, which scripts want; without it, kind returns while the node is still starting.

## What kind made

The node is a container like any other:

```console runnable
$ docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Ports}}'
NAMES               IMAGE                    PORTS
dev-control-plane   kindest/node:v1.37.0     127.0.0.1:38115->6443/tcp
```

Port 6443 is the API server, published on a random port of `127.0.0.1` only. The node is on a Docker network called `kind`, which every kind cluster shares.

kind also wrote a **context** into kubectl's configuration, `~/.kube/config`, and made it the current one:

```console runnable
$ kubectl config get-contexts
CURRENT   NAME       CLUSTER    AUTHINFO   NAMESPACE
*         kind-dev   kind-dev   kind-dev
$ kubectl config view --minify
apiVersion: v1
clusters:
- cluster:
    certificate-authority-data: DATA+OMITTED
    server: https://127.0.0.1:38115
  name: kind-dev
contexts:
- context:
    cluster: kind-dev
    user: kind-dev
  name: kind-dev
current-context: kind-dev
kind: Config
users:
- name: kind-dev
  user:
    client-certificate-data: DATA+OMITTED
    client-key-data: DATA+OMITTED
```

A kubeconfig has three lists, like a Docker context split in parts:

- **clusters**: where an API server is (`server`) and the CA certificate that proves it.
- **users**: how to log in, here with a client certificate and key that kind made.
- **contexts**: a cluster and a user together, and optionally a namespace. `current-context` is the one kubectl uses when you do not pass `--context`.

`--minify` shows only the current context's entries, and `DATA+OMITTED` hides the certificates; `--raw` would print them. `kubectl config use-context kind-dev` switches, `kind get kubeconfig --name dev` prints the cluster's kubeconfig, and `kind export kubeconfig --name dev` writes it into `~/.kube/config` again if it was lost.

```console runnable
$ kubectl cluster-info
Kubernetes control plane is running at https://127.0.0.1:38115
CoreDNS is running at https://127.0.0.1:38115/api/v1/namespaces/kube-system/services/kube-dns:dns/proxy

To further debug and diagnose cluster problems, use 'kubectl cluster-info dump'.
```

Two addresses, and a pointer: `kubectl cluster-info dump` writes the state of every namespace and the control plane's logs, which is a lot of output and the first thing to collect about a cluster that is misbehaving. The hint goes to **stdout**, not stderr, so a script that captures this command's output gets it too.

## Inside the cluster

```console runnable
$ kubectl get nodes -o wide
NAME                STATUS   ROLES           AGE   VERSION   INTERNAL-IP   EXTERNAL-IP   OS-IMAGE                       KERNEL-VERSION             CONTAINER-RUNTIME
dev-control-plane   Ready    control-plane   36s   v1.37.0   172.18.0.2    <none>        Debian GNU/Linux 13 (trixie)   6.12.76-linuxkit (arm64)   containerd://2.3.4
```

- **INTERNAL-IP** is the container's address on the `kind` network.
- **OS-IMAGE** is the node image's Debian, but **KERNEL-VERSION** is the kernel of the machine running Docker, here Docker Desktop's VM: every node, and every Pod, shares it, as containers always do.
- **CONTAINER-RUNTIME** is containerd 2.3 inside the node, not the Docker Engine.

```console runnable
$ kubectl get pods -A
NAMESPACE            NAME                                        READY   STATUS    RESTARTS   AGE
kube-system          coredns-559f6c778d-n7wfg                    1/1     Running   0          25s
kube-system          coredns-559f6c778d-npbvd                    1/1     Running   0          25s
kube-system          etcd-dev-control-plane                      1/1     Running   0          34s
kube-system          kindnet-nl2f6                               1/1     Running   0          25s
kube-system          kube-apiserver-dev-control-plane            1/1     Running   0          34s
kube-system          kube-controller-manager-dev-control-plane   1/1     Running   0          34s
kube-system          kube-proxy-cqvxb                            1/1     Running   0          25s
kube-system          kube-scheduler-dev-control-plane            1/1     Running   0          34s
local-path-storage   local-path-provisioner-75f7fc7dc5-6w5qt     1/1     Running   0          25s
```

`-A` is every namespace. The control plane Pods are named after their node: the kubelet starts them from files in `/etc/kubernetes/manifests` on the node, as **static Pods**. **CoreDNS** answers the cluster's DNS names, like Docker's embedded DNS server; **kube-proxy** programs the node's firewall so that Services' addresses reach their Pods, like the routing mesh; **kindnet** gives Pods their addresses.

Those Pods' containers are not Docker containers. `docker ps` shows only the node; the node's own containerd runs the rest, and `crictl`, the CRI's command-line client, lists them from inside it:

```console runnable
$ docker exec dev-control-plane crictl ps
CONTAINER           IMAGE               CREATED             STATE               NAME                      ATTEMPT             POD ID              POD                                         NAMESPACE
cedb8cca2853c       fbccbf70a429f       13 seconds ago      Running             coredns                   0                   7eece06351cbd       coredns-559f6c778d-n7wfg                    kube-system
9904e1132e00f       fbccbf70a429f       13 seconds ago      Running             coredns                   0                   fea73e7429757       coredns-559f6c778d-npbvd                    kube-system
ce0e9b43f25aa       0771a8a05619f       13 seconds ago      Running             local-path-provisioner    0                   3ca681c76973c       local-path-provisioner-75f7fc7dc5-6w5qt     local-path-storage
9def618b55c45       8e13ccc0aaa68       24 seconds ago      Running             kindnet-cni               0                   7117258ef8256       kindnet-nl2f6                               kube-system
4908ff6f430bb       550b682d81d41       24 seconds ago      Running             kube-proxy                0                   5140af5f9935a       kube-proxy-cqvxb                            kube-system
60e97959c6fd4       c2e426bbd1cd6       36 seconds ago      Running             etcd                      0                   d732c9b78a70d       etcd-dev-control-plane                      kube-system
f5208733ce23b       b1ad0e33c9012       36 seconds ago      Running             kube-controller-manager   0                   fa982fecba5b1       kube-controller-manager-dev-control-plane   kube-system
9fef6b6cdf801       384eabc4fe526       36 seconds ago      Running             kube-scheduler            0                   24808c7a26bfd       kube-scheduler-dev-control-plane            kube-system
1b40239ee8c67       6003d52023b9d       36 seconds ago      Running             kube-apiserver            0                   c120eaff898c2       kube-apiserver-dev-control-plane            kube-system
```

Nine containers for the nine Pods above, one each, newest first. Read the columns against `docker ps`:

- **CONTAINER** and **POD ID** are two different ids, because a Pod is not a container: the Pod id belongs to the **sandbox**, the extra container that holds the namespaces the Pod's containers join. `docker ps` has nothing like it; a Pod with two containers would show two rows with one POD ID.
- **IMAGE** is a truncated image **id**, not a name — `crictl ps` does not resolve it to a tag, and the two `coredns` rows share `fbccbf70a429f` because both Pods run the same image. `crictl images` maps the ids to names.
- **ATTEMPT** is how many times the kubelet has restarted this container, the same number `kubectl get pods` prints under RESTARTS, `0` on a cluster that came up cleanly.
- **NAME** is the container's name inside the Pod, so it is short and repeats across Pods, where `docker ps` names are unique per engine.

`crictl ps`, `crictl images`, `crictl logs` and `crictl inspect` are the node-level equivalents of `docker ps`, `docker images`, `docker logs` and `docker inspect`, and they are how you debug a node where kubectl cannot help.

```quiz
id: kind-docker-ps
question: "A kind cluster runs a Deployment with three Pods. How many containers does `docker ps` on the host show for the cluster?"
options:
  - "Three, one per Pod"
  - "Twelve: the Pods and the control plane"
  - text: "One, the node container: the Pods run in the node's own containerd"
    correct: true
  - "None: kind does not use Docker"
explain: "`docker exec <node> crictl ps` lists the containers inside the node."
```

## A configuration file

Flags cover little; a cluster's shape goes in a configuration file:

```yaml title="kind.yaml"
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraPortMappings:
      - containerPort: 30080
        hostPort: 8081
```

- `nodes` lists the node containers, each with a `role`: `control-plane` or `worker`.
- `extraPortMappings` publishes ports of the node container when kind creates it, like `docker run -p 8081:30080`. A Service of type **NodePort** with `nodePort: 30080` then answers on the host's port 8081. Docker cannot publish ports of a container that already runs, so the mappings must be decided before the cluster exists.

```console runnable
$ kind create cluster --name lab --config kind.yaml --wait 90s
$ docker ps --format '{{.Names}} {{.Ports}}'
lab-control-plane 127.0.0.1:39805->6443/tcp, 0.0.0.0:8081->30080/tcp
```

A worker node is one more entry, and one more container; here a second node added about 150 MB of memory:

```yaml
nodes:
  - role: control-plane
  - role: worker
```

```console runnable
$ kind create cluster --name two --config two.yaml --wait 120s
 ✓ Ensuring node image (kindest/node:v1.37.0) 🖼️
 ✓ Preparing nodes 📦 📦
 ✓ Writing configuration 📜
 ✓ Starting control-plane 🕹️
 ✓ Installing CNI 🔌
 ✓ Installing StorageClass 💾
 ✓ Joining worker nodes 🚜
 ✓ Waiting ≤ 2m0s for control-plane = Ready ⏳
$ kubectl get nodes
NAME                STATUS     ROLES           AGE   VERSION
two-control-plane   Ready      control-plane   31s   v1.37.0
two-worker          NotReady   <none>          16s   v1.37.0
```

`--wait` waits for the control plane only; the worker becomes Ready a few seconds later, once kindnet runs on it.

Another Kubernetes version is another node image: `--image kindest/node:v1.36.4@sha256:…`, with the digest from the release notes of the kind version you use, since node images are built for a kind release.

```command
id: kind-config-create
question: "Create a kind cluster named `ci` from the configuration file `kind.yaml`."
accept:
  - kind create cluster --name ci --config kind.yaml
  - kind create cluster --config kind.yaml --name ci
  - kind create cluster -n ci --config kind.yaml
  - kind create cluster --config kind.yaml -n ci
pattern: '^kind create cluster ((--name|-n) ci --config kind\.yaml|--config kind\.yaml (--name|-n) ci)$'
```

## Your own images

The node has its own containerd with its own images, so an image you build is not in the cluster until you copy it there:

```console runnable
$ docker build -t lab/hello:1 .
$ kind load docker-image lab/hello:1 --name lab
Image: "lab/hello:1" with ID "sha256:809278378d6d9167d61330866c46d3bf19b36f7e2ed872cfe3a02f64ac34eb00" not yet present on node "lab-control-plane", loading...
```

`kind load docker-image` saves the image from Docker and imports it into every node's containerd. A Pod that uses `lab/hello:1` then starts from that copy, because a tag other than `latest` gets the pull policy `IfNotPresent`; the next lesson explains the policies.

Images from registries are pulled by the node's containerd itself, straight from the registry. In the sandbox, the lesson setups add one file to the node so that Docker Hub pulls go through the sandbox's mirror, as the node's Docker does; containerd reads it at each pull:

```toml title="/etc/containerd/certs.d/docker.io/hosts.toml, in the node"
server = "https://registry-1.docker.io"

[host."http://172.19.0.2:5000"]
  capabilities = ["pull", "resolve"]
```

`server` is the registry itself, and each `host` is a mirror tried first. The mirror is written by its address, because the name `mirror` does not resolve inside kind's nodes.

```quiz
id: kind-load-vs-pull
question: "You build `lab/hello:1` on the node and a Pod that uses it starts without ever contacting a registry. What made that work?"
options:
  - text: "`kind load docker-image` saved it from Docker and imported it into every node's containerd, and a tag other than `latest` gets the pull policy `IfNotPresent`, so the node used its copy"
    correct: true
  - text: "The node's containerd and the node's Docker share one image store, so a build is immediately visible to Kubernetes"
    why: "They are separate stores on the same node, which is exactly why the image has to be loaded."
  - text: "kind mounts the Docker image store into each node read-only"
    why: "Nothing is mounted; `kind load` copies the image in, reporting it as \"not yet present on node\"."
  - text: "The Pod pulled it from the sandbox mirror, which kind configures to serve local builds"
    why: "The mirror serves Docker Hub pulls. It has no knowledge of an image you built locally."
explain: "Images that do come from a registry are pulled by the node's own containerd. In the sandbox that goes through a `hosts.toml` under `/etc/containerd/certs.d/docker.io/`, read at each pull, where the mirror has to be written as an address because the name `mirror` does not resolve inside kind's nodes."
```

## A first Deployment

```console runnable
$ kubectl create deployment hello --image=lab/hello:1 --port=8080
deployment.apps/hello created
$ kubectl create service nodeport hello --tcp=80:8080 --node-port=30080
service/hello created
$ kubectl rollout status deploy/hello
Waiting for deployment "hello" rollout to finish: 0 of 1 updated replicas are available...
deployment "hello" successfully rolled out
$ kubectl get pods -o wide
NAME                     READY   STATUS    RESTARTS   AGE   IP           NODE                NOMINATED NODE   READINESS GATES
hello-57b94c5b94-gv8p9   1/1     Running   0          2s    10.244.0.5   lab-control-plane   <none>           <none>
$ curl localhost:8081
hello from kind
```

The request goes to port 8081, which Docker publishes to the node's port 30080; kube-proxy's rules send the NodePort to the Service, and the Service to the Pod's port 8080 at `10.244.0.5`. The `hello` in `kubectl create service nodeport hello` is also the selector: the Service picks Pods labelled `app=hello`, which is the label `kubectl create deployment hello` gave them.

## Docker Desktop's Kubernetes

Docker Desktop can run a cluster for you. In the Dashboard, the **Kubernetes** view has **Create cluster**, which asks for a provisioning method:

| | kubeadm | kind |
| --- | --- | --- |
| Nodes | one | one or more |
| Kubernetes version | fixed by Desktop | yours to choose |
| Start | about a minute | about 30 seconds |
| Enhanced Container Isolation | not supported | supported: the nodes run as unprivileged containers |
| Image store | classic or containerd | containerd image store only |

- Its context is **`docker-desktop`**: `kubectl config use-context docker-desktop`.
- Desktop installs kubectl at `/usr/local/bin/kubectl` on a Mac, and **Stop** removes the cluster's containers and that kubectl.
- The cluster is not upgraded when Desktop is; **Reset cluster** recreates it at the current version, and it is also the fix for a cluster in a bad state.
- Its own images come from Docker Hub unless an administrator sets `KubernetesImagesRepository`; `docker desktop kubernetes images list` lists them.

```quiz
id: desktop-k8s-provisioners
question: "Docker Desktop's Create cluster offers kubeadm and kind. You need three nodes, a specific Kubernetes version, and Enhanced Container Isolation. Which one, and why?"
options:
  - text: "kind: it is the only one of the two that does multiple nodes, lets you choose the version, and supports ECI, because its nodes run as unprivileged containers"
    correct: true
  - text: "kubeadm, which is the production-shaped option and therefore the more capable one"
    why: "In Desktop it is the more constrained one: a single node, a version fixed by Desktop, and no ECI support."
  - text: "Either, since the provisioning method only affects how long the cluster takes to start"
    why: "Start time differs - about 30 seconds against about a minute - but so do nodes, version choice, ECI and the image store."
  - text: "kubeadm, because kind requires the classic image store which ECI does not allow"
    why: "Reversed: kind requires the *containerd* image store, and it is the one that supports ECI."
explain: "Either way the context is `docker-desktop`. Two things to know afterwards: **Stop** removes the cluster's containers and the kubectl Desktop installed at `/usr/local/bin/kubectl`, and the cluster is not upgraded when Desktop is - **Reset cluster** recreates it at the current version, which is also the fix for a cluster in a bad state."
```

## Costs and side effects

- **Memory.** The sandbox's node used about 1 GiB with a single-node cluster running, and about 150 MB more with a worker.
- **Disk.** The node image takes 1.3 GB, and each node keeps its own images.
- **The kernel.** Every node's kubelet sets a few kernel settings of the machine it runs on. On Docker Desktop's VM, the one that changes is `kernel.panic`, from 0 to 10, which makes the VM reboot 10 seconds after a kernel panic instead of hanging. Desktop's own Kubernetes does the same. This is the one cost that is **not** given back: `sysctl kernel.panic` still reads 10 after `kind delete cluster`, because the kubelet sets it on the way up and nothing restores it on the way down. A node container's own settings go with the container; a setting the kubelet made on the shared kernel does not.

`kind delete cluster --name dev` removes the node containers and the context; `kind get clusters` lists what is left:

```console runnable
$ kind delete cluster --name dev
Deleting cluster "dev" ...
Deleted nodes: ["dev-control-plane"]
$ kind get clusters
No kind clusters found.
```

```mistakes
- **Forgetting port mappings.** A NodePort is not reachable from the host unless `extraPortMappings` published it when the cluster was created.
- **Running kubectl against the wrong cluster.** Check `kubectl config current-context`, or pass `--context`.
- **`docker ps` to debug Pods.** The Pods are inside the node; use kubectl, or `docker exec <node> crictl ps`.
- **Expecting built images to be in the cluster.** Load them with `kind load docker-image`, or push them to a registry the nodes can reach.
- **Mixing node images and kind versions.** Use the images, by digest, that your kind release lists.
```

```quiz
id: kind-kernel-panic-persists
question: "`kind delete cluster` has removed the node containers, yet `sysctl kernel.panic` still reads 10 instead of 0. Is something left over?"
options:
  - text: "Yes, permanently: every node's kubelet sets a few kernel settings on the machine it runs on, and nothing restores them on the way down"
    correct: true
  - text: "No - that reading comes from the node container's own namespace, which is gone with it"
    why: "The command is run on the machine, and a setting the kubelet made on the shared kernel is not namespaced away."
  - text: "Yes, but only until the next reboot of the node container"
    why: "There is no node container any more. The value sits on the VM's kernel."
  - text: "No: kind restores every setting it changed when the cluster is deleted"
    why: "The measurement says otherwise, and this is the one cost the lesson flags as not given back."
explain: "`kernel.panic` going from 0 to 10 makes the VM reboot ten seconds after a kernel panic rather than hanging, which is harmless and arguably better - but it illustrates the boundary. A node container's own settings go with the container; a setting made on the shared kernel does not. Docker Desktop's own Kubernetes does the same."
```

## Practice

```task
id: create-cluster
title: A cluster with a published NodePort
goal: "Write `~/lab/k8s/kind.yaml` for one control-plane node whose port `30080` is published on the node's port `8081`, and create a kind cluster named `lab` from it. The node image is already in Docker, so this takes about a minute and a half."
hints:
  - "`extraPortMappings` takes `containerPort` and `hostPort`."
  - "`kind create cluster --name lab --config ~/lab/k8s/kind.yaml --wait 90s` returns once the node is Ready."
setup: |
  kind delete cluster --name lab >/dev/null 2>&1
  rm -rf /home/learner/lab/k8s /home/learner/.kube
  mkdir -p /home/learner/lab/k8s
  docker pull -q kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5 >/dev/null
checks:
  - name: kind has a cluster named lab
    run: kind get clusters
    expect: lab
  - name: Its node is Ready
    run: kubectl --context kind-lab get node lab-control-plane -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
    expect: "True"
    within: 60
  - name: The node's port 30080 is published on 8081
    run: docker port lab-control-plane 30080/tcp | head -1
    expect: 0.0.0.0:8081
  - name: kubectl uses the context kind-lab
    run: kubectl config current-context
    expect: kind-lab
solution: |
  cat > /home/learner/lab/k8s/kind.yaml <<'EOF'
  kind: Cluster
  apiVersion: kind.x-k8s.io/v1alpha4
  nodes:
    - role: control-plane
      extraPortMappings:
        - containerPort: 30080
          hostPort: 8081
  EOF
  kind create cluster --name lab --config /home/learner/lab/k8s/kind.yaml --wait 90s
```

```task
id: first-deployment
title: A local image behind a NodePort
goal: "The button below makes sure the cluster `lab` runs and writes `~/lab/k8s/hello/Dockerfile`. Build it as `lab/hello:1`, copy the image into the cluster, run it as a Deployment named `hello` with **2** replicas, and expose its port 8080 through a NodePort Service named `hello` on node port `30080`, so that `curl localhost:8081` answers."
hints:
  - "`kind load docker-image lab/hello:1 --name lab`"
  - "`kubectl create deployment hello --image=lab/hello:1 --replicas=2 --port=8080`"
  - "`kubectl create service nodeport hello --tcp=80:8080 --node-port=30080`"
setup: |
  @include shared/cluster.sh
  kubectl delete deploy,svc hello --ignore-not-found >/dev/null 2>&1
  # the task asks for NodePort 30080 by number, and a node port is cluster-wide: a Service in
  # any namespace still holding it makes the create fail with "provided port is already
  # allocated". Later lessons in this module put their own Services on it, so free it from
  # whoever has it rather than assuming it is the hello of a previous attempt
  kubectl get svc -A -o json | jq -r '.items[] | select(any(.spec.ports[]?; .nodePort == 30080)) | "\(.metadata.namespace) \(.metadata.name)"' | while read -r ns n; do kubectl -n "$ns" delete svc "$n" >/dev/null; done
  docker rmi -f lab/hello:1 >/dev/null 2>&1
  docker exec lab-control-plane crictl rmi docker.io/lab/hello:1 >/dev/null 2>&1
  mkdir -p /home/learner/lab/k8s/hello
  printf 'FROM busybox:1.37\nRUN mkdir /www && echo "hello from kind" > /www/index.html\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n' > /home/learner/lab/k8s/hello/Dockerfile
  docker pull -q busybox:1.37 >/dev/null
checks:
  - name: The node has lab/hello:1
    run: docker exec lab-control-plane crictl images -o json | jq -r '[.images[].repoTags[]] | index("docker.io/lab/hello:1") != null'
    expect: "true"
  - name: hello has 2 ready replicas of lab/hello:1
    run: kubectl get deploy hello -o jsonpath='{.status.readyReplicas} {.spec.template.spec.containers[0].image}'
    expect: 2 lab/hello:1
    within: 60
  - name: The Service hello is a NodePort on 30080
    run: kubectl get svc hello -o jsonpath='{.spec.type} {.spec.ports[0].nodePort} {.spec.ports[0].targetPort}'
    expect: NodePort 30080 8080
  - name: localhost:8081 answers through the cluster
    run: curl -s --max-time 3 localhost:8081
    expect: hello from kind
    within: 30
solution: |
  cd /home/learner/lab/k8s/hello
  docker build -t lab/hello:1 .
  kind load docker-image lab/hello:1 --name lab
  kubectl create deployment hello --image=lab/hello:1 --replicas=2 --port=8080
  kubectl create service nodeport hello --tcp=80:8080 --node-port=30080
  kubectl rollout status deploy/hello
```
