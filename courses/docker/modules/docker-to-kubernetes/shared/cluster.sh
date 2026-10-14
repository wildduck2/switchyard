# the kind cluster lab, as local-clusters builds it: one node, with the node's port 8081 on
# NodePort 30080; the first creation downloads kindest/node, later ones take 30 to 80 s
if ! kubectl --context kind-lab get nodes >/dev/null 2>&1; then
  kind delete cluster --name lab >/dev/null 2>&1
  mkdir -p /home/learner/lab/k8s
  [ -s /home/learner/lab/k8s/kind.yaml ] || cat > /home/learner/lab/k8s/kind.yaml <<'YAML'
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraPortMappings:
      - containerPort: 30080
        hostPort: 8081
YAML
  kind create cluster --name lab --config /home/learner/lab/k8s/kind.yaml --wait 100s >/dev/null 2>&1
fi
kubectl config use-context kind-lab >/dev/null 2>&1
# the node's containerd pulls from Docker Hub through the sandbox's mirror, by its address,
# since the name mirror does not resolve inside kind's nodes
m=$(getent hosts mirror | cut -d' ' -f1)
[ -z "$m" ] || docker exec lab-control-plane sh -c "mkdir -p /etc/containerd/certs.d/docker.io && printf '%s\n' 'server = \"https://registry-1.docker.io\"' '' '[host.\"http://$m:5000\"]' '  capabilities = [\"pull\", \"resolve\"]' > /etc/containerd/certs.d/docker.io/hosts.toml"
